//! Settings > Appearance > "App icon": the icon of rustyfiles' own shortcuts (the Start menu's, the desktop's, the one pinned to the
//! taskbar), which an update put back to the default every time someone changed it by hand (a Discord request, 2026-11-22). The chosen
//! icon is written into those shortcuts when it is chosen, after an install or an update, and at every start (an update may write the
//! shortcuts again after its own hook has run); an empty icon gives the shortcut back the program's own.
//!
//! Only shortcuts whose target is a `bd-explorer-rf.exe` are touched: a user's own shortcut of the same name to something else stays.

use std::path::{Path, PathBuf};

use crate::shortcut;

/// Use the icon of the installed File Explorer. The fork carries no Microsoft icon bytes.
pub fn explorer_icon_path() -> Option<String> {
    use windows::Win32::System::SystemInformation::GetWindowsDirectoryW;
    let mut buf = [0u16; 32768];
    let n = unsafe { GetWindowsDirectoryW(Some(&mut buf)) } as usize;
    if n == 0 || n >= buf.len() { return None; }
    let path = PathBuf::from(String::from_utf16_lossy(&buf[..n])).join("explorer.exe");
    Some(path.to_string_lossy().into_owned())
}

/// The name Velopack gives the shortcuts (the package title).
const LINKS: &[&str] = &["BD Explorer.lnk", "BD 탐색기.lnk", "BD Explorer (RF).lnk", "BD 탐색기 (RF).lnk", "BD Explorer (RF Portable).lnk", "BD 탐색기 (RF Portable).lnk"];

/// The installer's Start menu and Desktop, respecting redirected known folders.
fn installed_shortcut_dirs() -> Vec<PathBuf> {
    use windows::Win32::UI::Shell::FOLDERID_Programs;
    let programs = crate::desktop::items::known_folder(&FOLDERID_Programs).or_else(|| {
        std::env::var_os("APPDATA").map(|a| PathBuf::from(a).join(r"Microsoft\Windows\Start Menu\Programs"))
    });
    programs.into_iter().chain(crate::desktop::items::user_desktop_dir()).collect()
}

fn same_target(a: &Path, b: &Path) -> bool {
    if a.as_os_str().eq_ignore_ascii_case(b) { return true; }
    std::fs::canonicalize(a).ok().zip(std::fs::canonicalize(b).ok())
        .is_some_and(|(a, b)| a.as_os_str().eq_ignore_ascii_case(&b))
}

/// Only a Velopack installation, not a source build, portable folder or Store copy.
fn installed_targets(exe: &Path) -> Option<[PathBuf; 2]> {
    if !exe.file_name()?.eq_ignore_ascii_case("bd-explorer-rf.exe") { return None; }
    let current = exe.parent()?;
    if !current.file_name()?.eq_ignore_ascii_case("current") { return None; }
    let root = current.parent()?;
    if !root.join("Update.exe").is_file() || root.join(".portable").exists() { return None; }
    Some([exe.to_path_buf(), root.join("bd-explorer-rf.exe")])
}

fn owned_installed_link(path: &Path, targets: &[PathBuf], app_id: &str) -> Option<(shortcut::ShortcutInfo, shortcut::Details)> {
    if !std::fs::symlink_metadata(path).ok()?.file_type().is_file() { return None; }
    if shortcut::app_user_model_id(path).as_deref() != Some(app_id) { return None; }
    let link = shortcut::resolve(path).ok()?;
    if !link.args.is_empty() || !targets.iter().any(|t| same_target(t, &link.target)) { return None; }
    Some((link, shortcut::details(path).ok()?))
}

/// A repair install can create the English shortcut again. Keep the localized one, but never
/// remove an old link with a different target, arguments, workdir, hotkey or elevation setting.
fn redundant_link(old: &(shortcut::ShortcutInfo, shortcut::Details), new: &(shortcut::ShortcutInfo, shortcut::Details), targets: &[PathBuf]) -> bool {
    let (a, da) = old;
    let (b, db) = new;
    let default_icon = da.icon.is_empty() || da.icon_index == 0 && (targets.iter().any(|t| same_target(Path::new(&da.icon), t))
        || explorer_icon_path().is_some_and(|i| same_target(Path::new(&da.icon), Path::new(&i))));
    let standard_comment = da.comment.is_empty() || matches!(da.comment.as_str(), "BD Explorer" | "BD 탐색기");
    same_target(&a.target, &b.target) && a.args == b.args && same_target(&a.working_dir, &b.working_dir)
        && da.show == db.show && da.hotkey == db.hotkey && da.run_as_admin == db.run_as_admin
        && ((da.icon.as_str(), da.icon_index) == (db.icon.as_str(), db.icon_index) || default_icon)
        && (da.comment == db.comment || standard_comment)
}

fn localize_in(dir: &Path, targets: &[PathBuf], app_id: &str, name: &str) -> bool {
    let (wanted, old_name) = if name == "BD 탐색기" { ("BD 탐색기.lnk", "BD Explorer.lnk") } else { ("BD Explorer.lnk", "BD 탐색기.lnk") };
    let (old, new) = (dir.join(old_name), dir.join(wanted));
    let Some(old_info) = owned_installed_link(&old, targets, app_id) else { return false };
    if !new.exists() {
        // Unlike std::fs::rename on Windows, this never replaces a competing shortcut.
        return crate::fileops::rename_no_replace(&old, &new).is_ok();
    }
    let Some(new_info) = owned_installed_link(&new, targets, app_id) else { return false };
    if !redundant_link(&old_info, &new_info, targets) { return false; }
    std::fs::remove_file(&old).is_ok()
}

/// Rename only the installed app's default links in these two folders. The original .lnk (including
/// its AppUserModelID, target and metadata) is moved unchanged. Existing taskbar pins stay untouched.
pub fn localize_installed_shortcuts(exe: &Path, app_id: &str) -> usize {
    let Some(targets) = installed_targets(exe) else { return 0 };
    let name = crate::encoding::product_display_name();
    installed_shortcut_dirs().iter().filter(|d| localize_in(d, &targets, app_id, name)).count()
}

/// Uninstall either language's default link, only while it still belongs to this exact installation.
pub fn remove_installed_shortcuts(exe: &Path, app_id: &str) {
    let Some(targets) = installed_targets(exe) else { return };
    for dir in installed_shortcut_dirs() { remove_installed_links_in(&dir, &targets, app_id); }
}

fn remove_installed_links_in(dir: &Path, targets: &[PathBuf], app_id: &str) {
    for name in ["BD Explorer.lnk", "BD 탐색기.lnk"] {
        let link = dir.join(name);
        if owned_installed_link(&link, targets, app_id).is_some() {
            let _ = std::fs::remove_file(link);
        }
    }
}

/// The places rustyfiles' shortcuts are kept in: the Start menu's programs, the desktop, the taskbar's pins.
pub fn candidates() -> Vec<PathBuf> {
    let mut out = Vec::new();
    for dir in installed_shortcut_dirs() {
        for &link in LINKS { out.push(dir.join(link)); }
    }
    if let Some(appdata) = std::env::var_os("APPDATA").map(PathBuf::from) {
        let programs = appdata.join(r"Microsoft\Windows\Start Menu\Programs");
        let pins = appdata.join(r"Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar");
        for &link in LINKS {
            out.push(programs.join("BDExplorerRF").join(link));
            out.push(programs.join(link));
            out.push(pins.join(link));
        }
    }
    out.sort();
    out.dedup();
    out
}

/// Whether a shortcut's target is rustyfiles' program.
pub(crate) fn points_at_us(target: &str) -> bool {
    Path::new(target).file_name().is_some_and(|n| n.eq_ignore_ascii_case("bd-explorer-rf.exe"))
}

/// The icon (`path`, index) a shortcut should have for the choice `wanted` (`None`: the program's own, an empty location).
fn wanted_location(wanted: Option<&str>) -> (String, i32) {
    match wanted.map(str::trim).filter(|w| !w.is_empty()) {
        Some(w) => (w.to_string(), 0),
        None => (explorer_icon_path().unwrap_or_default(), 0),
    }
}

/// Writes the icon `wanted` into each of rustyfiles' shortcuts in `links` that does not have it yet; returns how many were changed.
/// Errors on one shortcut (a read-only file, a pin that is gone) do not stop the others. The shell is not told ([`apply`] tells it).
pub fn apply_to(links: &[PathBuf], wanted: Option<&str>) -> usize {
    let (icon, index) = wanted_location(wanted);
    let mut changed = 0;
    for link in links.iter().filter(|l| l.is_file()) {
        let Ok(mut d) = shortcut::details(link) else { continue };
        if !points_at_us(&d.target) || (d.icon.eq_ignore_ascii_case(&icon) && d.icon_index == index) {
            continue;
        }
        d.icon = icon.clone();
        d.icon_index = index;
        match shortcut::save(link, &d) {
            Ok(()) => changed += 1,
            Err(e) => log::warn!("app icon: {}: {e:#}", link.display()),
        }
    }
    changed
}

/// [`apply_to`] the usual places ([`candidates`]) and our entry under "Open with" (issue 5789), and the shell is told when anything
/// changed (it keeps icons in its cache). Returns how many shortcuts were changed.
pub fn apply(wanted: Option<&str>) -> usize {
    let changed = apply_to(&candidates(), wanted);
    let icon = wanted_location(wanted).0;
    let entry = crate::default_fm::set_app_icon((!icon.is_empty()).then_some(icon.as_str()), crate::default_fm::CLASSES);
    if changed > 0 || entry {
        unsafe {
            use windows::Win32::UI::Shell::{SHCNE_ASSOCCHANGED, SHCNF_IDLIST, SHChangeNotify};
            SHChangeNotify(SHCNE_ASSOCCHANGED, SHCNF_IDLIST, None, None);
        }
    }
    changed
}

/// The icon file `wanted` names as a window icon of `size` pixels: an `.ico` is loaded from its file, an `.exe` or `.dll` gives its
/// first icon. `None`: the program's own icon (resource 1 of bd-explorer-rf.exe, the one gpui's window class starts with).
pub(crate) fn load_window_icon(wanted: Option<&str>, size: i32) -> Option<windows::Win32::UI::WindowsAndMessaging::HICON> {
    use windows::Win32::System::LibraryLoader::GetModuleHandleW;
    use windows::Win32::UI::Shell::ExtractIconExW;
    use windows::Win32::UI::WindowsAndMessaging::{HICON, IMAGE_ICON, LR_DEFAULTCOLOR, LR_LOADFROMFILE, LoadImageW};
    use windows::core::PCWSTR;
    let (icon, _) = wanted_location(wanted);
    unsafe {
        if icon.is_empty() {
            let module = GetModuleHandleW(None).ok()?;
            return LoadImageW(Some(module.into()), PCWSTR(1 as *const u16), IMAGE_ICON, size, size, LR_DEFAULTCOLOR).ok().map(|h| HICON(h.0));
        }
        let w = crate::wide::wide(&icon);
        if Path::new(&icon).extension().is_some_and(|e| e.eq_ignore_ascii_case("ico")) {
            return LoadImageW(None, PCWSTR(w.as_ptr()), IMAGE_ICON, size, size, LR_LOADFROMFILE | LR_DEFAULTCOLOR).ok().map(|h| HICON(h.0));
        }
        let mut big = [HICON::default()];
        let mut small = [HICON::default()];
        if ExtractIconExW(PCWSTR(w.as_ptr()), 0, Some(big.as_mut_ptr()), Some(small.as_mut_ptr()), 1) == 0 {
            return None;
        }
        let (keep, drop) = if size > 20 { (big[0], small[0]) } else { (small[0], big[0]) };
        if !drop.is_invalid() {
            let _ = windows::Win32::UI::WindowsAndMessaging::DestroyIcon(drop);
        }
        (!keep.is_invalid()).then_some(keep)
    }
}

/// Puts the chosen icon on rustyfiles' own windows: the window class (so every window opened later has it) and each window now open
/// (so the taskbar button changes at once). The shortcuts alone are not enough: with "Combine taskbar buttons" on "When the taskbar
/// is full" or "Never" the running window's button shows the window's own icon, the program's default, not the pinned shortcut's
/// (#2386). Waits a few seconds for the first window, since this runs at start before one exists; returns how many windows it
/// changed. The icons are handed to the windows and kept: a window keeps using the handle, so it is never destroyed here.
pub fn apply_to_windows(wanted: Option<&str>) -> usize {
    use windows::Win32::Foundation::{HWND, LPARAM, WPARAM};
    use windows::core::BOOL;
    use windows::Win32::System::Threading::GetCurrentProcessId;
    use windows::Win32::UI::WindowsAndMessaging::{
        EnumWindows, GCLP_HICON, GCLP_HICONSM, GetClassNameW, GetWindowThreadProcessId, ICON_BIG, ICON_SMALL, SMTO_ABORTIFHUNG, SendMessageTimeoutW, SetClassLongPtrW, WM_SETICON,
    };
    unsafe extern "system" fn cb(h: HWND, l: LPARAM) -> BOOL {
        let out = unsafe { &mut *(l.0 as *mut Vec<isize>) };
        let mut pid = 0u32;
        unsafe { GetWindowThreadProcessId(h, Some(&mut pid)) };
        let mut name = [0u16; 32];
        let n = unsafe { GetClassNameW(h, &mut name) };
        // gpui's window class; the dock's and the desktop's windows are of it too and take the icon harmlessly. rf-gpui names it
        // "GPUI::Window"; the old fork's "Zed::Window" stayed here, so no window was found and the setting changed only the shortcuts
        // (Discord, 2026-12-20: "App icon fails to change")
        let class = String::from_utf16_lossy(&name[..n.max(0) as usize]);
        if pid == unsafe { GetCurrentProcessId() } && (class == "GPUI::Window" || class == "Zed::Window") {
            out.push(h.0 as isize);
        }
        BOOL(1)
    }
    let (Some(big), Some(small)) = (load_window_icon(wanted, 32), load_window_icon(wanted, 16)) else { return 0 };
    let mut windows: Vec<isize> = Vec::new();
    for _ in 0..40 {
        windows.clear();
        unsafe {
            let _ = EnumWindows(Some(cb), LPARAM(&mut windows as *mut _ as isize));
        }
        if !windows.is_empty() {
            break;
        }
        std::thread::sleep(std::time::Duration::from_millis(250));
    }
    for (i, &h) in windows.iter().enumerate() {
        let h = HWND(h as *mut _);
        unsafe {
            if i == 0 {
                SetClassLongPtrW(h, GCLP_HICON, big.0 as isize);
                SetClassLongPtrW(h, GCLP_HICONSM, small.0 as isize);
            }
            for (kind, icon) in [(ICON_BIG, big), (ICON_SMALL, small)] {
                let _ = SendMessageTimeoutW(h, WM_SETICON, WPARAM(kind as usize), LPARAM(icon.0 as isize), SMTO_ABORTIFHUNG, 500, None);
            }
        }
    }
    windows.len()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn installed_links_follow_ui_language_without_changing_metadata_or_another_app() {
        const ID: &str = "velopack.bd-explorer-rf";
        let dir = std::env::temp_dir().join(format!("bd-explorer-rf-shortcut-name-{}", std::process::id()));
        let current = dir.join("current");
        std::fs::create_dir_all(&current).unwrap();
        let exe = current.join("bd-explorer-rf.exe");
        let stub = dir.join("bd-explorer-rf.exe");
        let other = dir.join("other.exe");
        for path in [&exe, &stub, &other, &dir.join("Update.exe")] { std::fs::write(path, b"fixture").unwrap(); }
        let targets = installed_targets(&exe).unwrap();
        let en = dir.join("BD Explorer.lnk");
        let ko = dir.join("BD 탐색기.lnk");
        let create = |lnk: &Path, target: &Path, app_id: &str| crate::taskbar_pin::write_link(lnk, target, app_id).unwrap();
        // Fresh install: physically rename; retain the entire original shortcut, including icon, AUMID and workdir.
        create(&en, &stub, ID);
        let bytes = std::fs::read(&en).unwrap();
        assert!(localize_in(&dir, &targets, ID, "BD 탐색기"));
        assert!(!en.exists());
        assert_eq!(std::fs::read(&ko).unwrap(), bytes);
        assert!(!localize_in(&dir, &targets, ID, "BD 탐색기"));
        // Repair with duplicate same target, same identity and ordinary arguments: keep the existing localized link.
        create(&en, &stub, ID);
        assert!(localize_in(&dir, &targets, ID, "BD 탐색기"));
        assert_eq!(std::fs::read(&ko).unwrap(), bytes);
        assert!(!en.exists());
        // Language changed back to English.
        assert!(localize_in(&dir, &targets, ID, "BD Explorer"));
        assert_eq!(std::fs::read(&en).unwrap(), bytes);
        // Name collision with another program: never overwrite or delete its link, even if it carries the same ID.
        create(&ko, &other, ID);
        let other_bytes = std::fs::read(&ko).unwrap();
        assert!(!localize_in(&dir, &targets, ID, "BD 탐색기"));
        assert_eq!(std::fs::read(&en).unwrap(), bytes);
        remove_installed_links_in(&dir, &targets, ID);
        assert!(!en.exists());
        assert_eq!(std::fs::read(&ko).unwrap(), other_bytes);
        // Right executable but a different identity, or a user's custom arguments, is not an installer-owned link.
        create(&en, &exe, "Other.App");
        assert!(!localize_in(&dir, &targets, ID, "BD 탐색기"));
        std::fs::remove_file(&ko).unwrap();
        create(&ko, &exe, ID);
        let mut custom = shortcut::details(&ko).unwrap();
        custom.args = r"C:\Users".into();
        shortcut::save(&ko, &custom).unwrap();
        remove_installed_links_in(&dir, &targets, ID);
        assert!(en.is_file() && ko.is_file());
        // Portable copies and loose executables do not participate in installer shortcut migration.
        std::fs::write(dir.join(".portable"), b"").unwrap();
        assert!(installed_targets(&exe).is_none());
        assert!(installed_targets(&stub).is_none());
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn only_our_own_shortcuts_get_the_icon_and_the_default_clears_it() {
        crate::shell::ensure_com();
        let dir = std::env::temp_dir().join(format!("rf-app-icon-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let exe = dir.join("bd-explorer-rf.exe");
        let other = dir.join("notepad.exe");
        std::fs::write(&exe, b"x").unwrap();
        std::fs::write(&other, b"x").unwrap();
        let ours = dir.join("ours.lnk");
        let theirs = dir.join("theirs.lnk");
        shortcut::create(&ours, &exe).unwrap();
        shortcut::create(&theirs, &other).unwrap();
        let icon = dir.join("mine.ico").to_string_lossy().into_owned();
        let links = [ours.clone(), theirs.clone(), dir.join("gone.lnk")];
        assert_eq!(apply_to(&links, Some(&icon)), 1, "only the shortcut to bd-explorer-rf.exe");
        assert_eq!(shortcut::details(&ours).unwrap().icon, icon);
        assert_eq!(shortcut::details(&theirs).unwrap().icon, "");
        assert_eq!(apply_to(&links, Some(&icon)), 0, "nothing to do the second time");
        assert_eq!(apply_to(&links, None), 1);
        assert_eq!(shortcut::details(&ours).unwrap().icon, explorer_icon_path().unwrap_or_default(), "the default is the installed Windows File Explorer icon");
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
