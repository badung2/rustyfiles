//! Direct search of regular local text files, independent of the name index and Windows Search.
use std::fs::{self, File};
use std::io::{self, Read};
use std::ops::Range;
use std::path::Path;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, Instant};

use rf_core::{Entry, entry, textload};
use unicode_segmentation::UnicodeSegmentation as _;

// shortcut: skip large text files rather than allocating arbitrarily large decoded buffers.
const MAX_BYTES: usize = 8 * 1024 * 1024;
const PROBE_BYTES: usize = 4096;
const BATCH: usize = 32;
pub(crate) const PREVIEW_MAX_LINES: usize = 30;

pub(crate) struct SnippetLine {
    pub text: String,
    pub matches: Vec<Range<usize>>,
}

pub(crate) struct Snippet {
    pub first: usize,
    pub matched: usize,
    pub lines: Vec<SnippetLine>,
}

impl Snippet {
    pub(crate) fn visible_lines(&self, max: usize) -> impl Iterator<Item = (usize, &SnippetLine)> {
        let offset = self.matched - self.first;
        let start = offset.saturating_sub(max.saturating_sub(1) / 2).min(self.lines.len().saturating_sub(max));
        self.lines.iter().enumerate().skip(start).take(max).map(|(i, line)| (self.first + i, line))
    }
}

fn korean_hint() -> Option<&'static [u8]> {
    let korean = crate::i18n::active().code() == "ko-KR";
    #[cfg(windows)]
    let korean = korean || rf_win::encoding::legacy_ansi_codepage() == 949;
    korean.then_some(&b"kr"[..])
}

pub(crate) fn search(
    root: &Path,
    query: &str,
    include_hidden: bool,
    max_results: usize,
    cancel: &AtomicBool,
    mut send: impl FnMut(Vec<Entry>, Vec<Arc<Path>>, Vec<usize>),
) -> Option<Result<usize, String>> {
    let needle = entry::fold_case(query);
    if needle.is_empty() || max_results == 0 {
        return Some(Ok(0));
    }
    if !root.is_absolute() || rf_win::drives::is_network_path(root) || rf_win::ftp::is_remote(root)
        || rf_core::hyperdrive::is_cloud(root) || crate::archive_view::split(root).is_some()
    {
        return Some(Err(crate::t!("İçerik aramak için yerel bir klasör açın").into()));
    }
    let first = match fs::read_dir(root) {
        Ok(it) => it,
        Err(e) => return Some(Err(e.to_string())),
    };
    let hint = korean_hint();
    let mut dirs = vec![first];
    let (mut entries, mut parents, mut lines) = (Vec::new(), Vec::new(), Vec::new());
    let (mut bytes, mut chunk) = (Vec::new(), [0; 64 * 1024]);
    let mut flushed = Instant::now();
    let mut found = 0;

    while let Some(dir) = dirs.last_mut() {
        if cancel.load(Ordering::Relaxed) {
            return None;
        }
        let Some(item) = dir.next() else {
            dirs.pop();
            continue;
        };
        // Don't leave the first matches waiting while a large folder is scanned.
        if !entries.is_empty() && flushed.elapsed() >= Duration::from_millis(80) {
            send(std::mem::take(&mut entries), std::mem::take(&mut parents), std::mem::take(&mut lines));
            flushed = Instant::now();
        }
        let Ok(item) = item else { continue };
        let name = item.file_name();
        let Some(name) = name.to_str() else { continue };
        let Ok(meta) = item.metadata() else { continue };
        #[cfg(windows)]
        {
            use std::os::windows::fs::MetadataExt as _;
            use rf_core::attrs;
            let flags = meta.file_attributes();
            // Never follow junctions or hydrate online-only placeholders while scanning.
            if (!include_hidden && flags & attrs::HIDDEN != 0)
                || flags & (attrs::REPARSE_POINT | attrs::OFFLINE | attrs::RECALL_ON_OPEN | attrs::RECALL_ON_DATA_ACCESS) != 0
            {
                continue;
            }
        }
        #[cfg(not(windows))]
        if !include_hidden && name.starts_with('.') {
            continue;
        }
        let path = item.path();
        if meta.is_dir() {
            #[cfg(unix)]
            if matches!(path.to_str(), Some("/proc" | "/sys" | "/dev")) {
                continue;
            }
            if let Ok(child) = fs::read_dir(&path) {
                dirs.push(child);
            }
            continue;
        }
        if !meta.is_file() || meta.len() == 0 || meta.len() > MAX_BYTES as u64 {
            continue;
        }
        let Some(line) = File::open(&path)
            .and_then(|file| read_text(file, hint, cancel, &mut bytes, &mut chunk))
            .ok().flatten().and_then(|text| matching_line(&text, &needle, cancel))
        else { continue };
        let Some(parent) = path.parent() else { continue };
        let Ok(Some(entry)) = rf_win::stat_entry(parent, name) else { continue };
        entries.push(entry);
        parents.push(parent.into());
        lines.push(line);
        found += 1;
        if found == 1 || entries.len() == BATCH || flushed.elapsed() >= Duration::from_millis(80) {
            send(std::mem::take(&mut entries), std::mem::take(&mut parents), std::mem::take(&mut lines));
            flushed = Instant::now();
        }
        if found == max_results {
            break;
        }
    }
    if cancel.load(Ordering::Relaxed) {
        return None;
    }
    if !entries.is_empty() {
        send(entries, parents, lines);
    }
    Some(Ok(found))
}

fn read_text(
    file: impl Read,
    hint: Option<&[u8]>,
    cancel: &AtomicBool,
    bytes: &mut Vec<u8>,
    chunk: &mut [u8],
) -> io::Result<Option<String>> {
    bytes.clear();
    // The file might have grown since enumeration. Bound the read as well as the metadata test.
    let mut file = file.take(MAX_BYTES as u64 + 1);
    file.by_ref().take(PROBE_BYTES as u64).read_to_end(bytes)?;
    if cancel.load(Ordering::Relaxed) || !textload::looks_like_text(bytes) {
        return Ok(None);
    }
    loop {
        if cancel.load(Ordering::Relaxed) {
            return Ok(None);
        }
        let n = file.read(chunk)?;
        if n == 0 {
            break;
        }
        if bytes.len() + n > MAX_BYTES {
            return Ok(None);
        }
        bytes.extend_from_slice(&chunk[..n]);
    }
    let (text, _) = match hint {
        Some(hint) => textload::detect_and_decode_with_hint(bytes, Some(hint)),
        None => textload::detect_and_decode(bytes),
    };
    Ok((!text.contains('\0')).then_some(text))
}

fn matching_line(text: &str, needle: &str, cancel: &AtomicBool) -> Option<usize> {
    for (i, line) in text.lines().enumerate() {
        if cancel.load(Ordering::Relaxed) {
            return None;
        }
        if entry::contains_folded(line, needle) {
            return Some(i);
        }
    }
    None
}

/// Only the selected search hit is opened again; if its old line moved, find a current match.
pub(crate) fn preview(path: &Path, query: &str, hinted_line: usize, cancel: &AtomicBool) -> Option<Snippet> {
    let meta = fs::symlink_metadata(path).ok()?;
    if !meta.is_file() || meta.len() > MAX_BYTES as u64 || cancel.load(Ordering::Relaxed) {
        return None;
    }
    #[cfg(windows)]
    {
        use std::os::windows::fs::MetadataExt as _;
        use rf_core::attrs;
        if meta.file_attributes() & (attrs::REPARSE_POINT | attrs::OFFLINE | attrs::RECALL_ON_OPEN | attrs::RECALL_ON_DATA_ACCESS) != 0 {
            return None;
        }
    }
    let text = read_text(File::open(path).ok()?, korean_hint(), cancel, &mut Vec::new(), &mut [0; 64 * 1024]).ok()??;
    let needle = entry::fold_case(query);
    let matched = if text.lines().nth(hinted_line).is_some_and(|line| entry::contains_folded(line, &needle)) {
        hinted_line
    } else {
        matching_line(&text, &needle, cancel)?
    };
    if cancel.load(Ordering::Relaxed) {
        return None;
    }
    Some(snippet(&text, &needle, matched))
}

// The folded search can compose or remove characters. Map its first hit back to the original
// text before cropping a long line; do not allocate an offset table for a whole minified file.
fn match_offset(line: &str, needle: &str) -> usize {
    let folded = entry::fold_case(line);
    let Some(at) = folded.find(needle) else { return 0 };
    if line.is_ascii() { return at; }
    let mut bytes = 0;
    let mut part = String::new();
    for (start, grapheme) in line.grapheme_indices(true) {
        entry::fold_case_into(grapheme, &mut part);
        bytes += part.len();
        if bytes > at {
            return line[..start].chars().count();
        }
    }
    0
}

/// Ranges in the original (short, already cropped) preview line. Folding whole graphemes
/// preserves NFC equivalence and keeps the highlights on valid UTF-8 boundaries.
fn highlights(line: &str, needle: &str) -> Vec<Range<usize>> {
    if needle.is_empty() { return Vec::new(); }
    let mut folded = String::new();
    let mut from = Vec::new();
    let mut part = String::new();
    for (start, grapheme) in line.grapheme_indices(true) {
        entry::fold_case_into(grapheme, &mut part);
        from.extend(std::iter::repeat_n(start..start + grapheme.len(), part.len()));
        folded.push_str(&part);
    }
    let mut result: Vec<Range<usize>> = Vec::new();
    for (at, _) in folded.char_indices() {
        if !folded[at..].starts_with(needle) { continue; }
        let span = from[at].start..from[at + needle.len() - 1].end;
        // StyledText expects disjoint, sorted spans; overlapping matches share one color.
        if let Some(last) = result.last_mut() && span.start < last.end {
            last.end = last.end.max(span.end);
        } else {
            result.push(span);
        }
    }
    result
}

fn snippet(text: &str, needle: &str, matched: usize) -> Snippet {
    let mut first = matched.saturating_sub((PREVIEW_MAX_LINES - 1) / 2);
    let available = text.lines().skip(first).take(PREVIEW_MAX_LINES).count();
    first = first.saturating_sub(PREVIEW_MAX_LINES - available);
    let lines = text.lines().enumerate().skip(first).take(PREVIEW_MAX_LINES).map(|(i, line)| {
        // A minified source can have megabytes in one line. Keep the part around the match, not its first bytes.
        let offset = if i == matched { match_offset(line, needle).saturating_sub(24) } else { 0 };
        let mut chars = line.chars().skip(offset);
        let mut sample: String = chars.by_ref().take(200).collect();
        // Mark the displayed source only, not the ellipses added by the preview.
        let mut matches = highlights(&sample, needle);
        if offset > 0 {
            sample.insert(0, '…');
            for span in &mut matches {
                span.start += '…'.len_utf8();
                span.end += '…'.len_utf8();
            }
        }
        if chars.next().is_some() { sample.push('…'); }
        SnippetLine { text: sample, matches }
    }).collect();
    Snippet { first, matched, lines }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn finds_text_in_utf8_utf16_and_cp949_without_treating_binary_as_text() {
        let mut bytes = Vec::new();
        let mut chunk = [0; 4096];
        let cancelled = AtomicBool::new(false);
        let mut scan = |data: &[u8], needle, hint| read_text(data, hint, &cancelled, &mut bytes, &mut chunk)
            .unwrap().and_then(|text| matching_line(&text, needle, &cancelled)).is_some();
        assert!(scan(b"<?php echo HELLO; ?>", "hello", None));
        let wide: Vec<u8> = [0xfeff].into_iter().chain("<!-- 한글 -->".encode_utf16()).flat_map(u16::to_le_bytes).collect();
        assert!(scan(&wide, "한글", None));
        let cp949 = "3c2520c7d1b1db20bcc6bdbab8a620b0cbbbf6c7d520253e";
        let cp949: Vec<u8> = (0..cp949.len()).step_by(2).map(|i| u8::from_str_radix(&cp949[i..i + 2], 16).unwrap()).collect();
        assert!(scan(&cp949, "한글", Some(b"kr")));
        assert!(!scan(b"BIN\x00HELLO", "hello", None));
        cancelled.store(true, Ordering::Relaxed);
        assert!(!scan(b"HELLO", "hello", None));
    }

    #[test]
    fn source_highlights_keep_original_spelling_and_all_visible_matches() {
        let matched = |line: &str, query: &str| {
            highlights(line, &entry::fold_case(query))
                .iter().map(|r| line[r.clone()].to_owned()).collect::<Vec<_>>()
        };
        assert_eq!(matched("Chipset Dll log DLL dll", "DLL"), vec!["Dll", "DLL", "dll"]);
        assert_eq!(matched("한글 DLL 한글", "한글"), vec!["한글", "한글"]);
        assert_eq!(matched("e\u{301} É", "é"), vec!["e\u{301}", "É"]);
        assert_eq!(matched("한 한", "한"), vec!["한", "한"]);
        assert_eq!(matched("İ ı I", "i"), vec!["İ", "ı", "I"]);
        assert_eq!(matched("aaa", "aa"), vec!["aaa"]);
        assert!(matched("nothing to show", "").is_empty());
        assert!(matched("nothing to show", "DLL").is_empty());
    }

    #[test]
    fn the_matching_source_line_is_cropped_using_original_character_offsets() {
        let text = format!("{} DLL another Dll", "e\u{301}".repeat(300));
        let snippet = snippet(&text, "dll", 0);
        let first = &snippet.lines[0];
        assert!(first.text.starts_with('…'));
        assert_eq!(first.matches.iter().map(|r| &first.text[r.clone()]).collect::<Vec<_>>(), vec!["DLL", "Dll"]);
        let text = format!("{}…{}", "x".repeat(300), "y".repeat(300));
        let snippet = super::snippet(&text, "…", 0);
        let first = &snippet.lines[0];
        assert_eq!(first.matches.len(), 1);
        assert!(first.matches[0].start > 0);
        assert!(first.matches[0].end < first.text.len());
    }

    #[test]
    fn snippet_keeps_the_hit_visible_near_both_file_ends() {
        let text = (0..40).map(|i| format!("source line {i}")).collect::<Vec<_>>().join("\n");
        let top = snippet(&text, "source line 0", 0);
        assert_eq!(top.visible_lines(4).map(|(n, _)| n).collect::<Vec<_>>(), vec![0, 1, 2, 3]);
        let bottom = snippet(&text, "source line 39", 39);
        assert_eq!(bottom.lines.len(), PREVIEW_MAX_LINES);
        assert_eq!(bottom.visible_lines(4).map(|(n, _)| n).collect::<Vec<_>>(), vec![36, 37, 38, 39]);
    }

    #[test]
    fn a_source_scan_delivers_matching_paths_only_and_honors_the_cap() {
        let root = std::env::temp_dir().join(format!("rf-source-search-{}", std::process::id()));
        fs::create_dir_all(root.join("nested")).unwrap();
        fs::write(root.join("needle.asp"), "no hit in the body").unwrap();
        fs::write(root.join("nested").join("default.asp"), "<% ' Needle %>").unwrap();
        fs::write(root.join("info.php"), "<?php /* Needle */").unwrap();
        let mut found = Vec::new();
        let count = search(&root, "needle", false, 1, &AtomicBool::new(false), |entries, parents, _lines| {
            found.extend(entries.into_iter().zip(parents).map(|(e, p)| p.join(&*e.name)));
        });
        assert_eq!(count.unwrap().unwrap(), 1);
        assert_eq!(found.len(), 1);
        let mut both = Vec::new();
        let count = search(&root, "needle", false, 10, &AtomicBool::new(false), |entries, parents, _lines| {
            both.extend(entries.into_iter().zip(parents).map(|(e, p)| p.join(&*e.name)));
        });
        let _ = fs::remove_dir_all(&root);
        assert_eq!(count.unwrap().unwrap(), 2);
        assert!(both.contains(&root.join("nested").join("default.asp")));
        assert!(both.contains(&root.join("info.php")));
    }
}
