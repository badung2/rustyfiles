//! Installing and updating through Velopack (see notes/design/2026-11-08-install-update-design.md):
//! the Setup.exe on GitHub Releases installs per user, updates come from the same Releases.
//! A copy that wasn't installed by Velopack (a dev build, scripts/install.ps1) runs without
//! updates.

use crate::settings::SettingsExt as _;
use std::path::{Path, PathBuf};
use std::io::Read;
use sha2::{Digest, Sha256};
use std::sync::Mutex;
use std::time::Duration;

use velopack::sources::UpdateSource;
use velopack::{VelopackAsset, VelopackAssetFeed};
use velopack::{UpdateCheck, UpdateInfo, UpdateManager, VelopackApp};

pub const REPO: &str = "https://github.com/badung2/rustyfiles";
pub const PACK_ID: &str = "bd-explorer-rf";
pub const RELEASE_CHANNEL: &str = "win";
const RELEASE_FEED_URL: &str = "https://github.com/badung2/rustyfiles/releases/latest/download/releases.win.json";
/// AppUserModelID of the installed app (Velopack names shortcuts "velopack.<pack id>").
pub const APP_ID: &str = "velopack.bd-explorer-rf";

/// The id this copy's windows have on the taskbar: the portable copy's own, so that its windows neither group under the installed
/// copy's pinned button nor start the installed copy from it (discussion 1208). Notifications keep [`APP_ID`], which is the one
/// a shortcut is registered for.
pub fn window_app_id() -> &'static str {
    if rf_win::portable::data_dir().is_some() { "velopack.bd-explorer-rf.portable" } else { APP_ID }
}

/// Whether a process started with this first argument may apply a waiting update as it starts. Velopack does that before any code
/// of ours runs, and it ends every running rustyfiles process to do it.
///
/// WHY NOT EVERY PROCESS (the updater's log: an update from 0.7.0 to 0.7.2 was applied by a process
/// started with `--pick`, that is by another program's Open dialog; the dock, the picker, the quick search and the main app in the
/// background are all started without the user asking for rustyfiles). Only a start the user means as "open rustyfiles" applies it:
/// no argument, a folder or file to open, or a Settings page. Everything that begins with `--` otherwise is a side process (and
/// the updater's own hooks, which never apply anything). The update is not lost: the next such start applies it, and so does the
/// button in Settings and in the status bar.
///
/// WHY NOT A SHELL PLACE (issue 6154, this PC, 2026-12-24, beside Explorer with the dock on): rustyfiles is the default folder handler, so
/// opening Fonts starts it with `::{CLSID}\1\Fonts`. That start applied the waiting 1.3.4 update, Velopack ended the dock and the
/// guard, then restarted rustyfiles with the same Fonts argument. The new process handed Fonts to Explorer and exited, and the
/// dock did not come back. A shell place is handed to Explorer and this process ends, so it must not apply an update.
///
/// WHY NOT A `packaged` ONE (the update of issue 1711): started by a program inside an MSIX package, we can run inside that package too
/// (an Open/Save dialog there starts us with `--pick`, and with no rustyfiles running yet that process stays as the main app). Windows
/// can send what it writes under %LOCALAPPDATA% to the package's private folder while what it deletes there is really deleted: the
/// update from 1.1.5 to 1.1.6 removed the installed `current` and put the new one where only that package sees it, and rustyfiles was
/// gone after the next restart.
pub fn applies_update_at_start(first_arg: Option<&str>, packaged: bool, pending: Option<&str>, dismissed: Option<&str>) -> bool {
    if packaged {
        return false;
    }
    // Later on the update card means this version waits for the Restart button (issue 2076): the card only hid itself, and
    // the next start applied the update anyway. A newer waiting version was never put off, so it is not held back.
    if pending.is_some() && pending == dismissed {
        return false;
    }
    match first_arg {
        None => true,
        Some(a) if a.starts_with("--settings=") => true,
        Some(a) if rf_win::default_fm::is_shell_place(a) => false,
        Some(a) => !a.starts_with("--"),
    }
}

/// First thing in `main`: Velopack's install / update / uninstall hooks run here and exit.
pub fn startup() {
    VelopackApp::build()
        // Only the explicit Restart and update action may apply an update.
        .set_auto_apply_on_startup(false)
        // (an install registers nothing new by itself: what a new install may take over is asked in its first window, `ask_first_start`)
        .on_after_install_fast_callback(|_| after_install_or_update())
        .on_after_update_fast_callback(|_| {
            after_install_or_update();
            remember_dialogs_turned_off();
        })
        .on_before_uninstall_fast_callback(|_| before_uninstall())
        .run();
}

/// Registrations that are on follow this install: the default file manager, DirectLook's start
/// with Windows, and the Open/Save dialog DLL (a per-build copy).
fn after_install_or_update() {
    let Ok(me) = std::env::current_exe().map(|e| rf_win::package::launch_path(&e)) else { return };
    #[cfg(windows)]
    rf_win::app_icon::localize_installed_shortcuts(&me, APP_ID);
    if rf_win::default_fm::is_enabled(rf_win::default_fm::CLASSES) {
        let _ = rf_win::default_fm::enable(&me.display().to_string(), rf_win::default_fm::CLASSES);
    }
    // the start at sign-in written by an older version opened a window: it starts in the background now
    if rf_win::dialogs::starts_with_windows() {
        let _ = rf_win::dialogs::set_start_with_windows(&me, true);
    }
    if rf_win::dialogs::starts_with_windows_as("BDExplorerRFDirectLook") {
        let _ = rf_win::dialogs::set_start_with_windows_as("BDExplorerRFDirectLook", &me.with_file_name("bd-explorer-rf-directlook.exe"), &["--background"], true);
    }
    let _ = crate::dialog_registration(crate::DialogReg::Follow);
    // the icon the user chose for rustyfiles' shortcuts (the update wrote them with the default)
    if let Some(icon) = crate::settings::Settings::load().app_icon {
        rf_win::shell::ensure_com();
        rf_win::app_icon::apply(Some(&icon));
    }
}

/// Whether the first start's question has rustyfiles' Open/Save dialogs ticked: when they are off and it was not the user who
/// turned them off (the mark of `crate::set_file_dialogs`, issue 3007). Until 1.3.0 an install turned them on by itself in these
/// cases; see [`ask_first_start`] for why it asks now.
fn ticks_dialogs(already_on: bool, turned_off_by_hand: bool) -> bool {
    !already_on && !turned_off_by_hand
}

/// An update of an installed copy that finds the dialogs off: the user turned them off (or did not take them at the first start's
/// question), perhaps in a version that left no mark of that yet. The mark is written now (issue 3007).
fn remember_dialogs_turned_off() {
    if !rf_win::dialog_reg::is_enabled(rf_win::dialog_reg::CLASSES) {
        crate::mark_file_dialogs_off(true);
    }
}

/// Everything rustyfiles changed in Windows goes back (settings in %APPDATA% stay).
fn before_uninstall() {
    #[cfg(windows)]
    if let Ok(me) = std::env::current_exe() { rf_win::app_icon::remove_installed_shortcuts(&me, APP_ID); }
    let classes = rf_win::default_fm::CLASSES;
    if rf_win::default_fm::is_enabled(classes) {
        let _ = rf_win::default_fm::disable(classes);
    }
    // (its DLL stays, outside the install folder: a packaged app can keep the registration in a hive of its own, and without the DLL
    // that app opens no file dialog any more; see `dialog_registration`)
    let _ = rf_win::dialog_reg::disable(rf_win::dialog_reg::CLASSES);
    // "rustyfiles as the Windows shell": the next sign-in starts Explorer again, and so does this session when we were its shell
    // (issue 1086: the value stayed and named a file the uninstall had deleted)
    if rf_win::shell_switch::undo_for_uninstall() {
        log::info!("uninstall: the Windows shell was given back to Explorer");
    }
    let none = Path::new("");
    let _ = rf_win::dialogs::set_start_with_windows_as("BDExplorerRFDirectLook", none, &[], false);
    let _ = rf_win::dialogs::set_start_with_windows(none, false);
    // Explorer's auto-hide, if the Dock turned it on, back to the user's own value
    if let Some(dir) = crate::settings::path().and_then(|p| p.parent().map(Path::to_path_buf)) {
        rf_win::taskbar_autohide::release(&dir);
    }
    // DirectLook holds its exe open
    rf_win::single_instance::send_to(&crate::look::ipc::app_name(), &crate::look::ipc::Msg::Quit.encode());
    std::thread::sleep(Duration::from_millis(500));
    // and so does a running dock (a process of its own that outlives rustyfiles' window)
    crate::dock::control::stop_for_update();
    // The add-ons live beside rustyfiles' folder, so the uninstall would leave them (see `addons::root`): HyperDownload's browser
    // and "Open with" entries go first, while its program is there, then the folder (what a running add-on holds stays).
    crate::hyperdownload::unregister_host();
    if let Some(root) = crate::addons::root().filter(|r| !r.starts_with(crate::settings::local_data_dir().unwrap_or_default())) {
        rf_win::shell::ensure_com();
        crate::addons::remove_start_entries();
        let _ = std::fs::remove_dir_all(root);
    }
}

#[derive(Clone, Debug, PartialEq)]
pub enum State {
    /// Not installed by Velopack: no updates.
    NotInstalled,
    /// The Microsoft Store edition (an MSIX package): the Store updates it, Velopack never looks. Nothing waiting there, or the
    /// Store could not be asked.
    Store,
    /// The Store edition: the Store has a newer version; the About page and the Status Center lead to its page.
    StoreUpdate,
    Idle,
    Checking,
    UpToDate,
    /// Found by a check that was not to download it (auto-download is off): the About page offers to download it.
    Available(String),
    /// Version and percent downloaded.
    Downloading(String, u8),
    /// The delta packages have arrived and the full package is being built from them: no percent
    /// of its own, and it can take a minute (issue 3319: the card said "Downloading · 70%" for
    /// that whole time, so the update looked stuck).
    Preparing(String),
    /// Downloaded: applied on restart (or at the next start anyway).
    Ready(String),
    Failed(String),
}

static STATE: Mutex<Option<State>> = Mutex::new(None);

/// The downloaded version, when a release between this one and it is marked important (see [`IMPORTANT_MARK`]).
static IMPORTANT: Mutex<Option<String>> = Mutex::new(None);

/// The mark that makes a release an important one: a line in its release notes on GitHub, an HTML comment, so nobody reading the
/// notes sees it. WHY (0.8.6 left the dock empty): an update was always
/// announced the same quiet way, "ready, restart", which a fix for a broken dock should not be.
pub const IMPORTANT_MARK: &str = "<!-- rustyfiles: important -->";

/// Whether the downloaded `version` brings an important fix.
pub fn is_important(version: &str) -> bool {
    IMPORTANT.lock().unwrap_or_else(|p| p.into_inner()).as_deref() == Some(version)
}

/// "0.8.7", "v0.8.7", "0.8.7-beta.1" as numbers (a pre-release counts as its version).
fn version_parts(s: &str) -> Option<(u64, u64, u64)> {
    let core = s.trim().trim_start_matches('v').split(['-', '+']).next()?;
    let mut it = core.split('.').map(|x| x.parse::<u64>().ok());
    Some((it.next()??, it.next()??, it.next()??))
}

/// Whether one of `releases` (tag, notes) newer than `current` and not newer than `target` carries [`IMPORTANT_MARK`]: a copy that
/// skipped several releases is told when any of them was important.
fn any_important(releases: &[(String, String)], current: &str, target: &str) -> bool {
    let (Some(cur), Some(tgt)) = (version_parts(current), version_parts(target)) else { return false };
    releases.iter().any(|(tag, notes)| version_parts(tag).is_some_and(|v| v > cur && v <= tgt) && notes.contains(IMPORTANT_MARK))
}

/// Learn importance from the target package's own public feed notes, without a separate request
/// to GitHub's rate-limited releases API. The stable feed publishes the latest full package.
fn learn_importance(asset: &VelopackAsset) {
    let releases = [(asset.Version.clone(), asset.NotesMarkdown.clone())];
    let important = any_important(&releases, &version(), &asset.Version);
    if important {
        log::info!("update: {} is an important update", asset.Version);
    }
    *IMPORTANT.lock().unwrap_or_else(|p| p.into_inner()) = important.then(|| asset.Version.clone());
}
static PENDING: Mutex<Option<UpdateInfo>> = Mutex::new(None);
/// The update a check found and did not download (`State::Available`), for the About page's Download button.
static AVAILABLE: Mutex<Option<UpdateInfo>> = Mutex::new(None);

pub fn state() -> State {
    STATE.lock().unwrap().clone().unwrap_or(State::Idle)
}

fn set(s: State) {
    if matches!(s, State::Ready(_)) && !matches!(state(), State::Ready(_)) {
        *READY_SINCE.lock().unwrap() = Some(std::time::Instant::now());
    }
    *STATE.lock().unwrap() = Some(s);
}

static READY_SINCE: std::sync::Mutex<Option<std::time::Instant>> = std::sync::Mutex::new(None);

/// When the downloaded update became ready (the Status Center button pulses for a few seconds).
pub fn ready_since() -> Option<std::time::Instant> {
    *READY_SINCE.lock().unwrap()
}

/// A check or download is running (the About page redraws while this is true).
pub fn busy() -> bool {
    matches!(state(), State::Checking | State::Downloading(..) | State::Preparing(_))
}

/// `RUSTYFILES_FAKE_UPDATE=1` (test copies): check, download 0→100 % and "ready" without a network,
/// to see the About page's states.
fn fake_check(download: bool) {
    use std::thread::sleep;
    set(State::Checking);
    sleep(Duration::from_millis(1500));
    if !download {
        set(State::Available("9.9.9".into()));
        return;
    }
    fake_download();
}

fn fake_download() {
    use std::thread::sleep;
    for pct in (0..=100).step_by(4) {
        set(State::Downloading("9.9.9".into(), pct));
        sleep(Duration::from_millis(120));
    }
    set(State::Preparing("9.9.9".into()));
    sleep(Duration::from_millis(1500));
    // (`RUSTYFILES_FAKE_UPDATE=important`: the look of an important one)
    if std::env::var("RUSTYFILES_FAKE_UPDATE").is_ok_and(|v| v.trim() == "important") {
        *IMPORTANT.lock().unwrap_or_else(|p| p.into_inner()) = Some("9.9.9".into());
    }
    set(State::Ready("9.9.9".into()));
}

/// Importing a legacy configuration cannot opt this fork into upstream/pre-release channels.
pub fn set_update_channel(_channel: crate::settings::UpdateChannel) {}

/// One public stable feed, published by the owner's fork. Neither checking nor downloading needs the GitHub REST API.
struct ChannelSource;

fn stable_version(version: &str) -> Option<(u64, u64, u64)> {
    let v = version_parts(version)?;
    (format!("{}.{}.{}", v.0, v.1, v.2) == version).then_some(v)
}

fn valid_release_asset(asset: &VelopackAsset) -> bool {
    asset.PackageId == PACK_ID && asset.Type.eq_ignore_ascii_case("Full")
        && stable_version(&asset.Version).is_some()
        && asset.FileName == format!("{PACK_ID}-{}-full.nupkg", asset.Version)
        && asset.Size > 0 && asset.SHA256.len() == 64 && asset.SHA256.bytes().all(|c| c.is_ascii_hexdigit())
}

fn newer_asset(asset: &VelopackAsset, current: &str) -> bool {
    valid_release_asset(asset) && stable_version(&asset.Version).zip(stable_version(current)).is_some_and(|(a,b)| a > b)
}

fn is_nightly(version: &str) -> bool {
    version.split_once('-').is_some_and(|(_, pre)| pre.starts_with("nightly"))
}

/// Whether `offered` is a nightly build from before this copy was built (or of the same day, which cannot be told apart by the
/// version), for a copy that is not a nightly itself. Pure.
///
/// WHY (issue 6384): "1.3.5-nightly…" stands above "1.3.5-beta.2" in the order of versions whatever their dates are. A copy on the
/// Nightly channel that had taken beta.2 was given the nightly build of the day before, again after every start.
fn older_nightly(offered: &str, own: &str, built: i64) -> bool {
    if !is_nightly(offered) || is_nightly(own) {
        return false;
    }
    let Some(day) = offered.split_once("-nightly.").and_then(|(_, rest)| rest.split('.').next()?.parse::<u32>().ok()) else { return false };
    let Some(own_day) = chrono::DateTime::from_timestamp(built, 0).and_then(|t| t.format("%Y%m%d").to_string().parse::<u32>().ok()) else { return false };
    day <= own_day
}

/// [`older_nightly`] for this copy.
fn older_than_this(offered: &str) -> bool {
    env!("RUSTYFILES_BUILT").parse().is_ok_and(|built| older_nightly(offered, env!("CARGO_PKG_VERSION"), built))
}

/// Whether the channel of the settings takes `version` in a copy of version `own` built at `built`. Pure.
fn channel_takes(channel: crate::settings::UpdateChannel, version: &str, own: &str, built: i64) -> bool {
    channel.effective(own).accepts(version) && !older_nightly(version, own, built)
}

/// The two feeds of the Nightly channel as one. One that cannot be read leaves the other's releases, and only both failing is a
/// failed check. The difference packages are left out: each is made from the release before it in its OWN repository, so a chain
/// across the two never fits, and Velopack would download it before it turned to the full package. Pure.
fn nightly_feed<E: std::fmt::Display>(releases: Result<VelopackAssetFeed, E>, nightlies: Result<VelopackAssetFeed, E>) -> Result<VelopackAssetFeed, E> {
    let mut feed = match (releases, nightlies) {
        (Ok(mut all), Ok(more)) => {
            all.Assets.extend(more.Assets);
            all
        }
        (Ok(one), Err(e)) | (Err(e), Ok(one)) => {
            log::warn!("update: one of the two feeds of the Nightly channel could not be read: {e}");
            one
        }
        (Err(e), Err(_)) => return Err(e),
    };
    feed.Assets.retain(|a| a.Type.eq_ignore_ascii_case("Full"));
    Ok(feed)
}

fn parse_release_feed(json: &str) -> Result<VelopackAssetFeed, velopack::Error> {
    let mut feed: VelopackAssetFeed = serde_json::from_str(json)?;
    feed.Assets.retain(valid_release_asset);
    if feed.Assets.is_empty() {
        return Err(velopack::Error::Other("The BD Explorer release feed has no valid SHA-256 full packages".into()));
    }
    Ok(feed)
}

fn release_asset_url(asset: &VelopackAsset) -> Result<String, velopack::Error> {
    if !valid_release_asset(asset) { return Err(velopack::Error::Other("Invalid BD Explorer update asset".into())); }
    // Pin the download to the selected version: a newer release may be published between check and download.
    Ok(format!("{REPO}/releases/download/bd-explorer-{}/{}", asset.Version, asset.FileName))
}

impl UpdateSource for ChannelSource {
    fn get_release_feed(&self, _channel: &str, app: &velopack::bundle::Manifest, _staged_user_id: &str) -> Result<VelopackAssetFeed, velopack::Error> {
        if app.id != PACK_ID { return Err(velopack::Error::Other("Unexpected installed application identity".into())); }
        let options = velopack::HttpOptions { TimeoutMilliseconds: 18_000, ..Default::default() };
        let json = velopack::download::download_url_as_string(RELEASE_FEED_URL, Some(&options))?;
        parse_release_feed(&json)
    }
    fn download_release_entry(&self, asset: &VelopackAsset, local_file: &Path, progress_sender: Option<std::sync::mpsc::Sender<i16>>) -> Result<(), velopack::Error> {
        let url = release_asset_url(asset)?;
        velopack::download::download_url_to_file(&url, local_file, None, |p| {
            if let Some(sender) = &progress_sender { let _ = sender.send(p); }
        })
    }
}

/// Whether a version is a beta: it has a pre-release part ("0.7.0-beta.1"; build metadata after a plus does not count). Pure.
pub fn is_beta(version: &str) -> bool {
    version.split('+').next().unwrap_or("").contains('-')
}

fn install_packages_dir() -> Option<PathBuf> {
    if rf_win::package::is_packaged() { return None; }
    let exe = std::env::current_exe().ok()?;
    if !exe.file_name()?.eq_ignore_ascii_case("bd-explorer-rf.exe") { return None; }
    let current = exe.parent()?;
    if !current.file_name()?.eq_ignore_ascii_case("current") { return None; }
    let root = current.parent()?;
    (root.join("Update.exe").is_file() && !root.join(".portable").exists()).then(|| root.join("packages"))
}

fn manager() -> Option<UpdateManager> {
    install_packages_dir()?;
    let manager = UpdateManager::new(ChannelSource, None, None).ok()?;
    (manager.get_app_id() == PACK_ID && !manager.get_is_portable()).then_some(manager)
}

fn package_path(asset: &VelopackAsset) -> Option<PathBuf> {
    if !valid_release_asset(asset) { return None; }
    Some(install_packages_dir()?.join(&asset.FileName))
}

/// Velopack verifies a newly downloaded full package. It skips an existing final file, so
/// verify that file against the own-fork feed again before it can be used, including after restart.
fn verify_package(path: &Path, asset: &VelopackAsset) -> anyhow::Result<()> {
    anyhow::ensure!(valid_release_asset(asset), "Invalid BD Explorer update asset");
    let metadata = std::fs::symlink_metadata(path)?;
    anyhow::ensure!(metadata.file_type().is_file() && metadata.len() == asset.Size, "Update package size or file type is invalid");
    let mut file = std::fs::File::open(path)?;
    let mut hash = Sha256::new();
    let mut buffer = [0u8; 64 * 1024];
    loop {
        let n = file.read(&mut buffer)?;
        if n == 0 { break; }
        hash.update(&buffer[..n]);
    }
    anyhow::ensure!(format!("{:x}", hash.finalize()).eq_ignore_ascii_case(&asset.SHA256), "Update package SHA-256 is invalid");
    let manifest = velopack::bundle::load_bundle_from_file(path)?.read_manifest()?;
    anyhow::ensure!(manifest.id == PACK_ID && manifest.version.to_string() == asset.Version
        && manifest.main_exe.eq_ignore_ascii_case("bd-explorer-rf.exe"), "Update package application identity or version is invalid");
    Ok(())
}

/// This build's version (Velopack's when installed, else the crate's). Read once.
/// "0.1.0 · b241ace · 2026.11.08 02:40": the version, the commit and when it was built. The year stands first so the day and the
/// month cannot be swapped when the stamp is read (issue 1943).
pub fn version_full() -> String {
    let built = env!("RUSTYFILES_BUILT").parse::<i64>().ok().and_then(|s| chrono::DateTime::from_timestamp(s, 0));
    let when = built.map(|t| build_stamp(&t.with_timezone(&chrono::Local))).unwrap_or_default();
    format!("{} · {} · {when}", version(), env!("RUSTYFILES_COMMIT"))
}

fn build_stamp<Tz: chrono::TimeZone>(when: &chrono::DateTime<Tz>) -> String
where
    Tz::Offset: std::fmt::Display,
{
    when.format("%Y.%m.%d %H:%M").to_string()
}

pub fn version() -> String {
    static V: std::sync::OnceLock<String> = std::sync::OnceLock::new();
    V.get_or_init(|| manager().map(|m| m.get_current_version_as_string()).unwrap_or_else(|| env!("CARGO_PKG_VERSION").to_string())).clone()
}

/// Whether the difference packages between the installed version and the newest one are less to download than the full package.
/// Pure.
///
/// WHY WE DECIDE IT: Velopack does not (read in 1.2.161 and 1.3.39: `MaximumDeltasBeforeFallback` is set and never used). It chains
/// EVERY delta the feed lists between the two versions and turns to the full package only when patching fails. A copy updates
/// straight to the newest version, so one that is several releases behind got one delta per release it skipped. Measured on our
/// releases up to 0.8.0: a delta is about 10 MB whatever the release changed, the full package 39 MB, so three releases behind was
/// 31 MB of deltas, four 41 MB (more than the full package), seven 79 MB. And the feed lists only the ten newest releases: a copy
/// older than those would download the whole chain, fail to patch (the first delta is not made from its version) and then download
/// the full package as well. With this rule nobody downloads more than the full package, and nobody more than before.
pub fn deltas_are_the_smaller_download(deltas: &[u64], full: u64) -> bool {
    let sum = deltas.iter().fold(0u64, |all, one| all.saturating_add(*one));
    !deltas.is_empty() && sum < full
}

/// Outer guard for a release feed check (in addition to its HTTP timeout): a connection that
/// is made and then stalls (a proxy holding the socket, a half-open link) left the card saying "Checking…" until the app was closed
/// (a user in China, 2026-12-04: `api.github.com` answered its headers and then took over 20 s for the body, and the check never
/// came back).
const CHECK_TIMEOUT: std::time::Duration = std::time::Duration::from_secs(20);

/// Runs `f` on a thread of its own and gives up after `timeout`: `None` means it did not return in time, and its result is dropped.
fn within<T: Send + 'static>(timeout: std::time::Duration, f: impl FnOnce() -> T + Send + 'static) -> Option<T> {
    let (tx, rx) = std::sync::mpsc::channel();
    std::thread::spawn(move || {
        let _ = tx.send(f());
    });
    rx.recv_timeout(timeout).ok()
}

/// Looks for an update and, with `download`, downloads it; without, an update found is only told (`State::Available`) and waits
/// for the About page's Download button ([`download_available`]).
///
/// WHY `download` (a user on Discord, 2026-11-28, on 1.0.2: "I set to NOT download updates automatically, but it did download an
/// update. I don't want to update anything, until I do it myself."): the About page's "Check for updates" button downloaded what it
/// found whatever "Download updates automatically" said. With that switch off a check now only looks. Blocking: call off the UI
/// thread.
static UPDATE_OPERATION: Mutex<()> = Mutex::new(());

pub fn check(download: bool) {
    if let Ok(_operation) = UPDATE_OPERATION.try_lock() { check_with(download, false); }
}

/// [`check`] from the background checks: an update that waits for the restart stays shown as ready while the feed is asked (the
/// status bar's restart button does not blink away every two hours).
pub fn check_quietly(download: bool) {
    if let Ok(_operation) = UPDATE_OPERATION.try_lock() { check_with(download, true); }
}

/// Whether the feed's newest version `target` is newer than the update `waiting` for the restart, using SemVer precedence.
pub fn newer_than_waiting(target: &str, waiting: &str) -> bool {
    use std::cmp::Ordering;

    fn split(v: &str) -> Option<([&str; 3], Option<&str>)> {
        let v = v.trim().trim_start_matches('v');
        let v = v.split_once('+').map_or(v, |(version, _)| version);
        let (core, prerelease) = v
            .split_once('-')
            .map_or((v, None), |(core, prerelease)| (core, Some(prerelease)));
        if prerelease.is_some_and(|p| p.is_empty() || p.split('.').any(str::is_empty)) {
            return None;
        }
        let mut parts = core.split('.');
        let mut core = ["0"; 3];
        for part in &mut core {
            let Some(value) = parts.next() else { break };
            if value.is_empty() || !value.bytes().all(|b| b.is_ascii_digit()) {
                return None;
            }
            *part = value;
        }
        if parts.next().is_some() {
            return None;
        }
        Some((core, prerelease))
    }

    fn number_cmp(a: &str, b: &str) -> Ordering {
        let a = a.trim_start_matches('0');
        let b = b.trim_start_matches('0');
        let a = if a.is_empty() { "0" } else { a };
        let b = if b.is_empty() { "0" } else { b };
        a.len().cmp(&b.len()).then_with(|| a.cmp(b))
    }

    fn prerelease_cmp(a: &str, b: &str) -> Ordering {
        let a: Vec<_> = a.split('.').collect();
        let b: Vec<_> = b.split('.').collect();
        for (a, b) in a.iter().zip(&b) {
            let a_num = a.bytes().all(|c| c.is_ascii_digit());
            let b_num = b.bytes().all(|c| c.is_ascii_digit());
            let order = match (a_num, b_num) {
                (true, true) => number_cmp(a, b),
                (true, false) => Ordering::Less,
                (false, true) => Ordering::Greater,
                (false, false) => a.cmp(b),
            };
            if order != Ordering::Equal {
                return order;
            }
        }
        a.len().cmp(&b.len())
    }

    let Some((target_core, target_pre)) = split(target) else {
        return false;
    };
    let Some((waiting_core, waiting_pre)) = split(waiting) else {
        return false;
    };
    for (target, waiting) in target_core.iter().zip(waiting_core) {
        let order = number_cmp(target, waiting);
        if order != Ordering::Equal {
            return order == Ordering::Greater;
        }
    }
    match (target_pre, waiting_pre) {
        (None, Some(_)) => true,
        (Some(target), Some(waiting)) => prerelease_cmp(target, waiting) == Ordering::Greater,
        _ => false,
    }
}

/// How long a check waits before it asks GitHub again after GitHub said the rate limit is reached (issue 3701). GitHub counts
/// the calls of one address together and the allowance comes back over an hour. Asking again at once only spends the next
/// answer on the same refusal. A plain network failure sets no wait. That one may pass in a moment and the button should
/// work again at once.
const RATE_LIMIT_WAIT: Duration = Duration::from_secs(15 * 60);
static RATE_LIMITED_AT: Mutex<Option<std::time::Instant>> = Mutex::new(None);

/// Whether a failed check was refused for the rate limit and not for the network or anything else. Pure.
fn is_rate_limit(error: &str) -> bool {
    error.to_ascii_lowercase().contains("rate limit")
}

/// The wait still left after a rate limit answer at `limited_at`. Pure.
fn rate_limit_left(limited_at: Option<std::time::Instant>, now: std::time::Instant) -> Option<Duration> {
    let left = RATE_LIMIT_WAIT.checked_sub(now.duration_since(limited_at?))?;
    (!left.is_zero()).then_some(left)
}

fn check_with(download: bool, quiet: bool) {
    if std::env::var_os("RUSTYFILES_FAKE_UPDATE").is_some() {
        return fake_check(download);
    }
    let Some(um) = manager() else {
        set(State::NotInstalled);
        return;
    };
    // An update downloaded earlier waits for the restart. The feed is asked anyway: a newer release may have come out since, and
    // taking it now makes the one restart land on the newest version (the user, 2026-12-08: a copy found an update and could not look
    // again, and one several releases behind should come up to the newest in one update). Without anything newer, or when the feed
    // cannot be reached, the waiting update stays as it was.
    // Only an already verified package from this process may be kept pending.
    let waiting = PENDING.lock().unwrap_or_else(|p| p.into_inner()).as_ref()
        .map(|i| i.TargetFullRelease.clone())
        .filter(|a| newer_asset(a, &um.get_current_version_as_string()));
    let keep_waiting = |why: &str| match &waiting {
        Some(ready) => {
            log::info!("update: {why}; {} still waits for the restart", ready.Version);
            set(State::Ready(ready.Version.clone()));
            true
        }
        None => false,
    };
    if let Some(left) = rate_limit_left(*RATE_LIMITED_AT.lock().unwrap_or_else(|p| p.into_inner()), std::time::Instant::now()) {
        let minutes = left.as_secs().div_ceil(60);
        if !keep_waiting("the GitHub rate limit wait is still running") {
            set(State::Failed(format!("GitHub rate limit reached. Try again in about {minutes} minutes.")));
        }
        return;
    }
    if let Some(ready) = &waiting {
        learn_importance(ready);
    }
    if !(quiet && waiting.is_some()) {
        set(State::Checking);
    }
    let asking = um.clone();
    match within(CHECK_TIMEOUT, move || asking.check_for_updates()) {
        Some(Ok(UpdateCheck::UpdateAvailable(info)))
            if waiting.as_ref().is_some_and(|ready| info.TargetFullRelease.Version == ready.Version && info.TargetFullRelease.SHA256.eq_ignore_ascii_case(&ready.SHA256)) =>
        {
            keep_waiting("nothing newer in the feed");
        }
        Some(Ok(UpdateCheck::UpdateAvailable(mut info))) => {
            *RATE_LIMITED_AT.lock().unwrap_or_else(|p| p.into_inner()) = None;
            if !newer_asset(&info.TargetFullRelease, &um.get_current_version_as_string()) {
                set(State::Failed("The release feed does not offer a newer BD Explorer package".into()));
                return;
            }
            // The fork publishes full packages only. No upstream, delta or pre-release fallback.
            info.DeltasToTarget.clear();
            info.BaseRelease = None;
            if !download {
                let v = info.TargetFullRelease.Version.clone();
                let already_verified = package_path(&info.TargetFullRelease).is_some_and(|p| verify_package(&p, &info.TargetFullRelease).is_ok());
                if already_verified {
                    learn_importance(&info.TargetFullRelease);
                    *PENDING.lock().unwrap_or_else(|p| p.into_inner()) = Some(*info);
                    set(State::Ready(v));
                } else {
                    *AVAILABLE.lock().unwrap_or_else(|p| p.into_inner()) = Some(*info);
                    set(State::Available(v));
                }
                return;
            }
            fetch(&um, *info);
        }
        Some(Ok(_)) => {
            *RATE_LIMITED_AT.lock().unwrap_or_else(|p| p.into_inner()) = None;
            // A successful feed check no longer offers the previously downloaded release.
            *PENDING.lock().unwrap_or_else(|p| p.into_inner()) = None;
            *AVAILABLE.lock().unwrap_or_else(|p| p.into_inner()) = None;
            set(State::UpToDate)
        }
        Some(Err(e)) => {
            if is_rate_limit(&e.to_string()) {
                *RATE_LIMITED_AT.lock().unwrap_or_else(|p| p.into_inner()) = Some(std::time::Instant::now());
            }
            if !keep_waiting(&format!("the check failed ({e})")) {
                set(State::Failed(e.to_string()))
            }
        }
        None => {
            if !keep_waiting("GitHub did not answer") {
                set(State::Failed("GitHub did not answer within 20 seconds; check the connection".into()))
            }
        }
    }
}

/// Downloads the update a check found and left (`State::Available`), or looks again and downloads when there is none kept.
/// Blocking: call off the UI thread.
pub fn download_available() {
    let Ok(_operation) = UPDATE_OPERATION.try_lock() else { return };
    if std::env::var_os("RUSTYFILES_FAKE_UPDATE").is_some() {
        return fake_download();
    }
    let kept = AVAILABLE.lock().unwrap_or_else(|p| p.into_inner()).take();
    match (kept, manager()) {
        (Some(info), Some(um)) => fetch(&um, info),
        _ => check_with(true, false),
    }
}

/// What one progress value from Velopack means for the card: a percent while bytes arrive, and
/// the preparing state while the delta packages are patched into the full one (issue 3319). Pure.
fn progress_state(version: &str, pct: i16) -> State {
    if pct == velopack::PROGRESS_PREPARING {
        State::Preparing(version.to_string())
    } else {
        State::Downloading(version.to_string(), pct.clamp(0, 100) as u8)
    }
}

/// Downloads `info` and makes it the update applied at the next start.
fn fetch(um: &UpdateManager, info: UpdateInfo) {
    let asset = &info.TargetFullRelease;
    if !newer_asset(asset, &um.get_current_version_as_string()) {
        set(State::Failed("Invalid or non-newer update package".into()));
        return;
    }
    let Some(path) = package_path(asset) else { set(State::NotInstalled); return };
    let v = asset.Version.clone();
    // A stale or corrupt expected cache file would make Velopack skip the download. Remove only
    // that verified filename in our own packages directory, never a directory or symlink.
    if let Ok(metadata) = std::fs::symlink_metadata(&path) {
        if !metadata.file_type().is_file() || (verify_package(&path, asset).is_err() && std::fs::remove_file(&path).is_err()) {
            set(State::Failed("Cannot replace the invalid cached update package".into()));
            return;
        }
    }
    set(State::Downloading(v.clone(), 0));
    // Velopack reports 0–100 on a channel; mirror it into the state while it downloads
    let (tx, rx) = std::sync::mpsc::channel::<i16>();
    let pv = v.clone();
    let progress = std::thread::spawn(move || {
        for pct in rx {
            set(progress_state(&pv, pct));
        }
    });
    let result = um.download_updates(&info, Some(tx));
    let _ = progress.join();
    match result.map_err(|e| anyhow::anyhow!(e.to_string())).and_then(|()| verify_package(&path, &info.TargetFullRelease)) {
        Ok(()) => {
            learn_importance(&info.TargetFullRelease);
            *PENDING.lock().unwrap() = Some(info);
            set(State::Ready(v));
        }
        Err(e) => set(State::Failed(e.to_string())),
    }
}

/// Like Crew, look for a release periodically; never download or install without a user action.
pub fn spawn_checks(cx: &mut gpui::App, changed: impl Fn(&mut gpui::App) + 'static) {
    let fake = std::env::var_os("RUSTYFILES_FAKE_UPDATE").is_some();
    if !fake && (std::env::var_os("BD_EXPLORER_RF_CONFIG_DIR").is_some() || install_packages_dir().is_none()) { return; }
    cx.spawn(async move |cx| {
        let mut wait = Duration::from_secs(if fake { 2 } else { 30 });
        loop {
            cx.background_executor().timer(wait).await;
            let run = cx.background_executor().spawn(async move { check_quietly(false) });
            redraw_while_busy(cx).await;
            run.await;
            cx.update(|cx| changed(cx));
            if fake { break; }
            wait = Duration::from_secs(3600);
        }
    }).detach();
}

/// Redraws the windows a few times a second while a check or download runs (progress on About).
pub async fn redraw_while_busy(cx: &mut gpui::AsyncApp) {
    cx.background_executor().timer(Duration::from_millis(50)).await;
    while busy() {
        cx.update(|cx| cx.refresh_windows());
        cx.background_executor().timer(Duration::from_millis(150)).await;
    }
    cx.update(|cx| cx.refresh_windows());
}

/// Do not interrupt file operations or mounted cloud-drive writes to install an update.
fn restart_block_reason(cx: &gpui::App) -> Option<&'static str> {
    let running = cx.try_global::<crate::status_center::OpsGlobal>().map_or(0, |g| g.0.read(cx).running()) + crate::quick_search::launching();
    if running != 0 { return Some(crate::t!("Güncellemeden önce dosya işlemlerinin bitmesini bekleyin.")); }
    if crate::hyperdrive::mount::has_active_drives() { return Some(crate::t!("Önce hyperdrive sürücülerini ayırın.")); }
    None
}

fn update_notice(cx: &mut gpui::App, reason: String) {
    if let Some(w) = crate::workspace::main_windows(cx).into_iter().next() {
        let _ = w.update(cx, |_, window, cx| crate::prompt::notice(crate::t!("Güncellemeler"), reason, window, cx));
    }
    cx.refresh_windows();
}

fn prepare_restart() -> anyhow::Result<(UpdateManager, VelopackAsset)> {
    let _operation = UPDATE_OPERATION.try_lock().map_err(|_| anyhow::anyhow!("Update operation is already running"))?;
    let um = manager().ok_or_else(|| anyhow::anyhow!("BD Explorer is not installed"))?;
    // Never trust a local pending package solely because it is in the packages directory.
    let asset = PENDING.lock().unwrap_or_else(|p| p.into_inner()).as_ref().map(|i| i.TargetFullRelease.clone())
        .filter(|a| newer_asset(a, &um.get_current_version_as_string())).ok_or_else(|| anyhow::anyhow!("No verified update is waiting"))?;
    let path = package_path(&asset).ok_or_else(|| anyhow::anyhow!("Invalid update package location"))?;
    verify_package(&path, &asset)?;
    Ok((um, asset))
}

/// Explicit update restart. Verify on a worker, then recheck all running operations on the UI thread
/// before scheduling Velopack. A successful schedule uses the ordinary session/settings/index shutdown.
pub fn restart_to_update_saving(cx: &mut gpui::App) {
    cx.defer(|cx| {
        if let Some(reason) = restart_block_reason(cx) {
            update_notice(cx, reason.into());
            return;
        }
        cx.spawn(async move |cx| {
            let prepared = cx.background_executor().spawn(async { prepare_restart() }).await;
            cx.update(|cx| {
                let (um, asset) = match prepared {
                    Ok(p) => p,
                    Err(e) => { let reason = e.to_string(); set(State::Failed(reason.clone())); update_notice(cx, reason); return; }
                };
                if let Some(reason) = restart_block_reason(cx) { update_notice(cx, reason.into()); return; }
                let Ok(_operation) = UPDATE_OPERATION.try_lock() else {
                    update_notice(cx, crate::t!("Denetleniyor…").into());
                    return;
                };
                // An automatic check might have replaced the pending entry while preparation was running.
                let still_selected = PENDING.lock().unwrap_or_else(|p| p.into_inner()).as_ref().is_some_and(|i| {
                    let a = &i.TargetFullRelease;
                    a.FileName == asset.FileName && a.Version == asset.Version && a.Size == asset.Size && a.SHA256.eq_ignore_ascii_case(&asset.SHA256)
                });
                if !still_selected || !matches!(state(), State::Ready(_)) { update_notice(cx, crate::t!("Güncellemeleri denetle").into()); return; }
                crate::workspace::save_all_sessions(cx);
                crate::restart_windows::remember(cx);
                // Let Velopack show its ordinary progress and error dialog. Do not start a copy
                // of the installed executable containing the former RustyFiles logo animation.
                match um.wait_exit_then_apply_updates(&asset, false, true, Vec::<String>::new()) {
                    Ok(()) => {
                        rf_win::handover::GATE.leave_now();
                        // Only stop companion processes once the verified updater was successfully scheduled.
                        rf_win::single_instance::send_to(&crate::look::ipc::app_name(), &crate::look::ipc::Msg::Quit.encode());
                        crate::dock::control::stop_for_update();
                        crate::save_and_quit(cx);
                    }
                    Err(e) => {
                        crate::restart_windows::forget();
                        let reason = e.to_string();
                        set(State::Failed(reason.clone()));
                        update_notice(cx, reason);
                    }
                }
            });
        }).detach();
    });
}

/// The one-time "star it on GitHub" strip: after a week and 30 starts, until answered.
pub fn star_due(s: &crate::settings::Settings) -> bool {
    let now = chrono::Utc::now().timestamp_millis();
    !s.star_asked && s.first_start_ms > 0 && s.starts >= 30 && now - s.first_start_ms >= 7 * 24 * 3600 * 1000
}

/// Where a coffee is bought (the README's button).
pub const DONATE: &str = "https://www.buymeacoffee.com/ozerguzel";

const DAY_MS: i64 = 24 * 3600 * 1000;

/// The "buy me a coffee" strip: after two weeks and 40 starts, then again some weeks after each
/// answer, until turned off. Never on the same day as the star strip.
pub fn donate_due(s: &crate::settings::Settings) -> bool {
    donate_due_at(s, chrono::Utc::now().timestamp_millis())
}

fn donate_due_at(s: &crate::settings::Settings, now: i64) -> bool {
    if s.donate_never || star_due(s) || s.first_start_ms == 0 {
        return false;
    }
    if s.starts < 40 {
        return stuck_count_due(s, now);
    }
    let first = s.first_start_ms + 14 * DAY_MS;
    now >= first.max(s.donate_next_ms)
}

/// An install from before this had a count of starts that stood still while it ran in the background (`count_window_from_none`
/// has the reason): 2026-12-20, about when that was fixed.
const COUNT_FIXED_MS: i64 = 1_797_724_800_000;

/// The coffee strip for an install whose count stood still: it runs in the background, is two weeks old, was never shown the strip
/// and could not reach the 40 starts. It gets the strip once without them (the user, 2026-12-19); after its answer the usual rule
/// holds, with a count that moves again. An install made after the fix is not one of these.
fn stuck_count_due(s: &crate::settings::Settings, now: i64) -> bool {
    s.donate_seen == 0 && s.run_in_background && s.first_start_ms < COUNT_FIXED_MS && now >= s.first_start_ms + 14 * DAY_MS
}

/// How long the strip stays away after an answer: longer after a coffee than after "later".
pub fn donate_answered(s: &mut crate::settings::Settings, donated: bool) {
    let now = chrono::Utc::now().timestamp_millis();
    s.donate_next_ms = now + if donated { 120 } else { 30 } * DAY_MS;
    s.donate_seen = s.donate_seen.saturating_add(1);
}

/// Counted at each start of the app that opens a window (not for test copies or a dialog-only start). The very first start of a
/// new install also asks whether folders open in rustyfiles (`ask_first_start`).
pub fn count_start(cx: &mut gpui::App) {
    if std::env::var_os("BD_EXPLORER_RF_CONFIG_DIR").is_some() {
        return;
    }
    START_COUNTED.store(true, std::sync::atomic::Ordering::Relaxed);
    let now = chrono::Utc::now().timestamp_millis();
    let first = cx.global::<crate::settings::Settings>().first_start_ms == 0;
    crate::settings::update(cx, |s| {
        if s.first_start_ms == 0 {
            s.first_start_ms = now;
        }
        s.starts = s.starts.saturating_add(1);
    });
    if first {
        FIRST_START_ASK.store(true, std::sync::atomic::Ordering::Relaxed);
    }
}

/// The window of a start that [`count_start`] counted is about to open: its opening is not counted a second time.
static START_COUNTED: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

/// Whether a main window that opens while none is open is one more start. Pure.
fn window_counts_as_a_start(test_copy: bool, start_just_counted: bool) -> bool {
    !test_copy && !start_just_counted
}

/// A main window opens while none was open: one more start, for a copy that waits in the notification area or started at sign-in
/// with no window. There a window opens with no new process, so `starts` stood still, and the star and coffee strips, which wait
/// for 30 and 40 starts ([`star_due`], [`donate_due`]), never came. That is nearly everyone since running in the background became
/// the default (1.2.2): the strips were seen by far fewer people from then on. A window opening beside an open one is not a start,
/// as a second tab never was.
pub fn count_window_from_none(cx: &mut gpui::App) {
    let test_copy = std::env::var_os("BD_EXPLORER_RF_CONFIG_DIR").is_some();
    if !window_counts_as_a_start(test_copy, START_COUNTED.swap(false, std::sync::atomic::Ordering::Relaxed)) {
        return;
    }
    crate::settings::update(cx, |s| s.starts = s.starts.saturating_add(1));
}

/// Whether the first start asks to take over folders: not for a portable copy (it leaves the registry alone), not when another
/// file manager already opens folders for this user (taking that over would be a surprise; Quick setup offers it instead), and not
/// for the Microsoft Store edition (there the user turns it on in Settings or Quick setup).
fn asks_at_first_start(portable: bool, other_handler: bool, packaged: bool) -> bool {
    !portable && !other_handler && !packaged
}

/// Set by the first start of a new install ([`count_start`]) and taken when its first window is up ([`ask_first_start`]).
static FIRST_START_ASK: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

/// A new install asks once, in its first window, whether folders open in rustyfiles: the default file manager (Win+E, folders on
/// the desktop, the Recycle Bin, other programs' "Show in folder"), the catch of the Explorer windows other programs open, and, as
/// a tick in the question, rustyfiles in other programs' Open / Save dialogs. "Not now" leaves all of it to Quick setup on Home
/// and to Settings. Existing installs are not asked and keep what they have.
///
/// Up to 1.3.0 both were done with no question: the default file manager at the first start (the user, 2026-12-07: "otherwise why
/// would they download it") and the dialogs in the install hook (0.3.2). They are writes to the shell's and COM's classes in the
/// user's registry, and an unsigned installer making them with nobody clicking anything is what a trojan does: the sandboxes on
/// VirusTotal matched the 1.3.0 Setup with "Registry Persistence Mechanisms in Recycle Bin" and "Bypass UAC Using DelegateExecute",
/// and Microsoft Defender's cloud named it Trojan:Win32/Malgent and removed it from people's downloads (issues 3698, 3746, 2422).
/// The same registrations after a Yes in a window are the user's choice, and an automated run never gets there.
pub fn ask_first_start(cx: &mut gpui::App) {
    if !FIRST_START_ASK.swap(false, std::sync::atomic::Ordering::Relaxed) {
        return;
    }
    let portable = rf_win::portable::data_dir().is_some();
    let asks = cx.background_executor().spawn(async move {
        // let the window settle first, as the question about an interrupted copy does
        std::thread::sleep(Duration::from_millis(700));
        let classes = rf_win::default_fm::CLASSES;
        let other = rf_win::default_fm::other_folder_handler(classes).is_some_and(|o| o.program_exists);
        if !asks_at_first_start(portable, other, rf_win::package::is_packaged()) || rf_win::default_fm::is_enabled(classes) {
            return None;
        }
        Some(ticks_dialogs(rf_win::dialog_reg::is_enabled(rf_win::dialog_reg::CLASSES), crate::file_dialogs_turned_off_by_hand()))
    });
    cx.spawn(async move |cx| {
        let Some(dialogs) = asks.await else { return };
        let _ = cx.update(|cx| {
            let Some(w) = cx.active_window().or_else(|| cx.windows().first().copied()) else { return };
            let _ = w.update(cx, |_, window, cx| first_start_question(dialogs, window, cx));
        });
    })
    .detach();
}


/// The first question's text. While Smart App Control is on it ends with a line about the Open / Save dialogs: it blocks their
/// unsigned DLL inside browsers (issue 4165). The tick is left as it is; the user decides.
fn first_start_message() -> String {
    let base = crate::t!("Evet derseniz rustyfiles varsayılan dosya yöneticiniz olur: masaüstündeki klasörler, Win+E, Geri Dönüşüm Kutusu ve başka programların \"Klasörde göster\" komutu rustyfiles'ta açılır. İstediğiniz zaman Ayarlar'dan ya da Ana Sayfa'daki Hızlı kurulum'dan değiştirebilirsiniz.").to_string();
    if rf_win::smart_app_control::is_on() {
        format!("{base}\n\n{}", crate::t!("Akıllı Uygulama Denetimi açık: \"Aç / Kaydet pencerelerinde rustyfiles\" işaretliyken tarayıcılarda indirmeler engellenebilir (rustyfiles imzalanana kadar)."))
    } else {
        base
    }
}
fn first_start_question(dialogs: bool, window: &mut gpui::Window, cx: &mut gpui::App) {
    use crate::prompt::{Button, Check, Kind};
    let tick = std::rc::Rc::new(std::cell::Cell::new(dialogs));
    let picked = tick.clone();
    let yes = Button::new(crate::t!("Evet"), Kind::Primary, move |_, window, cx| {
        log::warn!("first start: the user chose rustyfiles as the file manager (Open / Save dialogs: {})", picked.get());
        crate::suggest::open_folders_in_rustyfiles(picked.get(), window, cx);
        Ok(())
    });
    let later = Button::new(crate::t!("Şimdi değil"), Kind::Normal, |_, _, _| Ok(()));
    let check = Check { label: crate::t!("Aç / Kaydet pencerelerinde rustyfiles").into(), note: "".into(), on: tick };
    crate::prompt::show_with_checks(
        crate::t!("Klasörler rustyfiles'ta açılsın mı?"),
        Some(first_start_message()),
        Vec::new(),
        vec![check],
        vec![yes, later],
        None,
        window,
        cx,
    );
}

#[cfg(test)]
mod tests {
    /// The restart into an update ends the process without closing a window, so the open tabs are saved by the one way in the
    /// interface has (issue 3684). No button may start the restart by itself again.
    #[test]
    fn every_restart_button_saves_the_open_tabs_first() {
        let settings = include_str!("settings_view.rs");
        assert!(settings.contains(r#"button("upd-web""#));
        assert!(settings.contains("open_url(RELEASES_URL)"));
        assert!(settings.contains(r#"button("upd-download""#));
        assert!(settings.contains(r#"button("upd-restart""#));
        for (name, src) in [
            ("settings_view.rs", settings),
            ("status_center.rs", include_str!("status_center.rs")),
            ("workspace.rs", include_str!("workspace.rs")),
        ] {
            assert!(!src.contains("spawn(crate::installer::restart_to_update)"), "{name} restarts without saving the session");
            assert!(src.contains("restart_to_update_saving(cx)"), "{name}");
        }
    }

    fn sample_asset() -> super::VelopackAsset {
        super::VelopackAsset { PackageId: super::PACK_ID.into(), Version: "1.3.7".into(),
            FileName: "bd-explorer-rf-1.3.7-full.nupkg".into(), Type: "Full".into(),
            Size: 1, SHA256: "a".repeat(64), ..Default::default() }
    }

    #[test]
    fn only_newer_stable_full_packages_of_this_fork_with_sha256_are_accepted() {
        use super::{valid_release_asset, newer_asset};
        let asset = sample_asset();
        assert!(valid_release_asset(&asset));
        assert!(newer_asset(&asset, "1.3.6"));
        assert!(!newer_asset(&asset, "1.3.7"));
        assert!(!newer_asset(&asset, "2.0.0"));
        for bad in [
            super::VelopackAsset { PackageId: "rustyfiles".into(), ..asset.clone() },
            super::VelopackAsset { FileName: "../bd-explorer-rf-1.3.7-full.nupkg".into(), ..asset.clone() },
            super::VelopackAsset { FileName: "rustyfiles-1.3.7-full.nupkg".into(), ..asset.clone() },
            super::VelopackAsset { SHA256: "".into(), ..asset.clone() },
            super::VelopackAsset { SHA256: "z".repeat(64), ..asset.clone() },
            super::VelopackAsset { Size: 0, ..asset.clone() },
            super::VelopackAsset { Type: "Delta".into(), ..asset.clone() },
            super::VelopackAsset { Version: "1.3.7-beta.1".into(), FileName: "bd-explorer-rf-1.3.7-beta.1-full.nupkg".into(), ..asset.clone() },
            super::VelopackAsset { Version: "1.3.7.4".into(), FileName: "bd-explorer-rf-1.3.7.4-full.nupkg".into(), ..asset.clone() },
        ] { assert!(!valid_release_asset(&bad), "{bad:?}"); }
    }

    #[test]
    fn public_feed_and_package_urls_use_no_api_and_pin_the_package_version() {
        assert_eq!(super::RELEASE_FEED_URL, "https://github.com/badung2/rustyfiles/releases/latest/download/releases.win.json");
        let asset = sample_asset();
        assert_eq!(super::release_asset_url(&asset).unwrap(),
            "https://github.com/badung2/rustyfiles/releases/download/bd-explorer-1.3.7/bd-explorer-rf-1.3.7-full.nupkg");
        let invalid = super::VelopackAsset { FileName: "../wrong.nupkg".into(), ..asset.clone() };
        assert!(super::release_asset_url(&invalid).is_err());
        let json = serde_json::to_string(&super::VelopackAssetFeed { Assets: vec![invalid, asset.clone()] }).unwrap();
        let feed = super::parse_release_feed(&json).unwrap();
        assert_eq!(feed.Assets.len(), 1);
        assert_eq!(feed.Assets[0].FileName, asset.FileName);
        assert!(super::parse_release_feed(r#"{"Assets":[]}"#).is_err());
        assert!(super::parse_release_feed("<html>unavailable</html>").is_err());
        let source = include_str!("installer.rs");
        let runtime = source.split("#[cfg(test)]").next().unwrap();
        assert!(!runtime.contains("GithubSource"));
        assert!(!runtime.contains("https://api.github.com"));
        assert!(runtime.contains("UpdateManager::new(ChannelSource, None, None)"));
    }

    #[test]
    fn cached_update_requires_the_feed_hash_and_the_same_manifest() {
        use std::io::Write as _;
        use sha2::{Digest, Sha256};
        let dir = std::env::temp_dir().join(format!("bd-explorer-rf-verified-package-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let mut asset = sample_asset();
        let path = dir.join(&asset.FileName);
        let zip_package = |id: &str, version: &str| {
            let mut zip = rf_archive::ZipWriter::new(std::fs::File::create(&path).unwrap());
            zip.start_file("bd-explorer-rf.nuspec", rf_archive::SimpleFileOptions::default()).unwrap();
            write!(zip, "<package><metadata><id>{id}</id><version>{version}</version><mainExe>bd-explorer-rf.exe</mainExe></metadata></package>").unwrap();
            zip.finish().unwrap();
            let bytes = std::fs::read(&path).unwrap();
            (bytes.len() as u64, format!("{:x}", Sha256::digest(bytes)))
        };
        (asset.Size, asset.SHA256) = zip_package(super::PACK_ID, "1.3.7");
        assert!(super::verify_package(&path, &asset).is_ok());
        // Correct file size alone is not enough; an altered cache must not be applied.
        let good_hash = asset.SHA256.clone();
        asset.SHA256 = "0".repeat(64);
        assert!(super::verify_package(&path, &asset).is_err());
        asset.SHA256 = good_hash;
        (asset.Size, asset.SHA256) = zip_package("rustyfiles", "1.3.7");
        assert!(super::verify_package(&path, &asset).is_err(), "wrong app even with a matching hash");
        (asset.Size, asset.SHA256) = zip_package(super::PACK_ID, "1.3.8");
        assert!(super::verify_package(&path, &asset).is_err(), "wrong version even with a matching hash");
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn background_checks_never_download_or_auto_apply() {
        assert!(super::manager().is_none(), "test binary is not an installed BD Explorer");
        assert_eq!(super::REPO, "https://github.com/badung2/rustyfiles");
        let source = include_str!("installer.rs");
        assert!(source.contains(".set_auto_apply_on_startup(false)"));
        let start = source.find("pub fn spawn_checks(").unwrap();
        let body = &source[start..start + source[start..].find("\n}").unwrap()];
        assert!(body.contains("check_quietly(false)"));
        assert!(!body.contains("check_quietly(true)"));
        assert!(!body.contains("download_available()"));
        let prepare = source.find("fn prepare_restart() ->").unwrap();
        let prepare = &source[prepare..prepare + source[prepare..].find("\n}").unwrap()];
        assert!(prepare.contains("verify_package(&path, &asset)"));
        assert!(!prepare.contains("get_update_pending_restart"));
        let restart = source.find("pub fn restart_to_update_saving(").unwrap();
        let rest = &source[restart..restart + source[restart..].find("\n}").unwrap()];
        assert_eq!(rest.matches("restart_block_reason(cx)").count(), 2, "recheck running jobs after verification");
        assert!(rest.contains("crate::save_and_quit(cx)"));
        assert!(!rest.contains("std::process::exit"));
        // Native updater progress/error feedback stays visible and there is no branded helper.
        assert!(rest.contains("wait_exit_then_apply_updates(&asset, false, true,"));
        assert!(!rest.contains("update_splash::launch"));
        assert!(!include_str!("lib.rs").contains("mod update_splash;"));
    }

    use super::{DAY_MS, RATE_LIMIT_WAIT, State, progress_state, build_stamp, donate_answered, donate_due, is_beta, is_rate_limit, rate_limit_left, star_due, newer_than_waiting, asks_at_first_start, ticks_dialogs, window_counts_as_a_start, within};

    #[test]
    fn the_first_question_ticks_the_open_save_dialogs_unless_the_user_turned_them_off() {
        assert!(ticks_dialogs(false, false), "a first install");
        assert!(!ticks_dialogs(false, true), "someone who turned them off (issue 3007)");
        assert!(!ticks_dialogs(true, false));
        assert!(!ticks_dialogs(true, true));
    }

    /// Nothing registers rustyfiles in the shell's or COM's classes without a click: not the install hook and not the first start
    /// (issue 3698: done silently by an unsigned installer, that is what antivirus programs call a trojan).
    #[test]
    fn an_install_and_a_first_start_register_nothing_by_themselves() {
        let src = include_str!("installer.rs");
        let part = |from: &str, to: &str| {
            let a = src.find(from).unwrap_or_else(|| panic!("{from}"));
            &src[a..a + src[a..].find(to).unwrap_or_else(|| panic!("{to}"))]
        };
        let hooks = part("pub fn startup()", "fn after_install_or_update()");
        assert!(!hooks.contains("DialogReg::Enable") && !hooks.contains("default_fm::enable"), "the install hook");
        let first = part("pub fn count_start(", "fn first_start_question(");
        assert!(!first.contains("default_fm::enable") && !first.contains("set_file_dialogs") && !first.contains("DialogReg::Enable"), "the first start");
    }

    #[test]
    fn the_build_stamp_reads_year_first() {
        let when = chrono::DateTime::from_timestamp(1_793_000_000, 0).unwrap();
        assert_eq!(build_stamp(&when), "2026.10.26 07:33");
    }

    /// An install whose count of starts stood still in the background gets the coffee strip once without the 40 starts.
    #[test]
    fn an_install_with_a_stuck_count_gets_the_coffee_strip_once() {
        let fixed = super::COUNT_FIXED_MS;
        let mut s = crate::settings::Settings::default();
        s.star_asked = true;
        s.run_in_background = true;
        s.starts = 3;
        s.first_start_ms = fixed - 20 * DAY_MS;
        assert!(super::donate_due_at(&s, fixed), "two weeks old, in the background, never shown");
        assert!(!super::donate_due_at(&s, s.first_start_ms + 13 * DAY_MS), "not two weeks yet");
        // answered: the usual rule from here (40 starts, and the wait after the answer)
        s.donate_seen = 1;
        assert!(!super::donate_due_at(&s, fixed));
        s.donate_seen = 0;
        s.run_in_background = false;
        assert!(!super::donate_due_at(&s, fixed), "its count always moved");
        s.run_in_background = true;
        s.first_start_ms = fixed + DAY_MS;
        assert!(!super::donate_due_at(&s, fixed + 30 * DAY_MS), "installed after the fix: counts as everyone");
        s.first_start_ms = fixed - 20 * DAY_MS;
        s.donate_never = true;
        assert!(!super::donate_due_at(&s, fixed));
    }

    /// A window that comes up from nothing is a start for the strips' count, except the window of a start already counted and
    /// anything in a test copy.
    #[test]
    fn a_window_from_nothing_is_one_more_start() {
        assert!(window_counts_as_a_start(false, false), "the tray copy shows its window again");
        assert!(!window_counts_as_a_start(false, true), "the window of the start count_start counted");
        assert!(!window_counts_as_a_start(true, false), "a test copy counts nothing");
    }

    /// A new install asks to take over folders, unless it is a portable copy or another file manager opens them already.
    #[test]
    fn the_first_start_asks_about_folders_only_when_nothing_else_opens_them() {
        assert!(asks_at_first_start(false, false, false));
        assert!(!asks_at_first_start(true, false, false), "a portable copy leaves the registry alone");
        assert!(!asks_at_first_start(false, true, false), "another file manager is kept");
        assert!(!asks_at_first_start(false, false, true), "the Store edition: Settings or Quick setup");
    }
    use std::time::Duration;

    /// Manual, needs the network: use the production URL and Velopack TLS setup (Windows certificate store).
    /// `cargo test -p rf-app --lib installer::tests::github_answers_through_the_windows_store -- --ignored --nocapture`
    #[test]
    #[ignore]
    fn github_answers_through_the_windows_store() {
        let options = velopack::HttpOptions { TimeoutMilliseconds: 18_000, ..Default::default() };
        let body = velopack::download::download_url_as_string(super::RELEASE_FEED_URL, Some(&options)).unwrap();
        let feed = super::parse_release_feed(&body).unwrap();
        for asset in feed.Assets {
            println!("{}: {}", asset.Version, super::release_asset_url(&asset).unwrap());
        }
    }

    /// The patch step after a delta download has no percent: the card says the update is being
    /// prepared instead of standing at the last download percent (issue 3319).
    #[test]
    fn the_patch_step_is_preparing_and_not_a_stuck_percent() {
        assert_eq!(progress_state("1.3.0", velopack::PROGRESS_PREPARING), State::Preparing("1.3.0".into()));
        assert_eq!(progress_state("1.3.0", 70), State::Downloading("1.3.0".into(), 70));
        assert_eq!(progress_state("1.3.0", 100), State::Downloading("1.3.0".into(), 100));
        assert_eq!(progress_state("1.3.0", 140), State::Downloading("1.3.0".into(), 100));
    }

    #[test]
    fn a_beta_is_a_version_with_a_pre_release_part() {
        assert!(is_beta("0.7.0-beta.1"));
        assert!(is_beta("1.0.0-rc.2+build.5"));
        assert!(!is_beta("0.6.5"));
        assert!(!is_beta("0.7.0"));
        assert!(!is_beta("0.7.0+with-a-hyphen-in-the-build-part"));
        assert!(!is_beta(""));
    }

    #[test]
    fn a_rate_limit_answer_starts_a_wait_and_a_network_failure_does_not() {
        assert!(is_rate_limit("http status: 403: API rate limit exceeded"));
        assert!(is_rate_limit("Rate Limit reached"));
        assert!(!is_rate_limit("connection reset by peer"));
        let at = std::time::Instant::now();
        assert_eq!(rate_limit_left(None, at), None);
        assert_eq!(rate_limit_left(Some(at), at), Some(RATE_LIMIT_WAIT));
        assert_eq!(rate_limit_left(Some(at), at + Duration::from_secs(60)), Some(RATE_LIMIT_WAIT - Duration::from_secs(60)));
        assert_eq!(rate_limit_left(Some(at), at + RATE_LIMIT_WAIT), None);
        assert_eq!(rate_limit_left(Some(at), at + RATE_LIMIT_WAIT + Duration::from_secs(60)), None);
    }

    #[test]
    fn a_check_that_does_not_come_back_is_given_up_on() {
        assert_eq!(
            within(Duration::from_millis(30), || {
                std::thread::sleep(Duration::from_millis(400));
                7
            }),
            None
        );
        assert_eq!(within(Duration::from_secs(5), || 7), Some(7));
    }

    #[test]
    fn channels_take_only_their_own_releases_and_a_test_build_keeps_its_channel() {
        use crate::settings::UpdateChannel::{Canary, Nightly, Stable};
        // Stable: full releases only, the installed copies of today never download a test build by themselves
        assert!(Stable.accepts("1.3.0") && !Stable.accepts("1.3.0-beta.2") && !Stable.accepts("1.4.0-nightly.20261218.abc1234"));
        // Canary: the betas and the release after them, never a nightly build
        assert!(Canary.accepts("1.3.0") && Canary.accepts("1.3.0-beta.2") && !Canary.accepts("1.4.0-nightly.20261218.abc1234"));
        // Nightly: everything, and until nightly builds exist it simply finds the canary and stable ones
        assert!(Nightly.accepts("1.3.0") && Nightly.accepts("1.3.0-beta.2") && Nightly.accepts("1.4.0-nightly.20261218.abc1234"));
        // a copy that is a test build follows at least its own channel, whatever the setting says
        assert_eq!(Stable.effective("1.3.0"), Stable);
        assert_eq!(Stable.effective("1.3.0-beta.2"), Canary, "installed by hand: the next betas and then the release");
        assert_eq!(Stable.effective("1.4.0-nightly.20261218.abc1234"), Nightly);
        assert_eq!(Canary.effective("1.3.0"), Canary);
        assert_eq!(Nightly.effective("1.3.0"), Nightly);
        // the old switch migrates: false is Stable, true is Canary, and both save back as the same boolean
        let old: crate::settings::UpdateChannel = toml::Value::Boolean(true).try_into().unwrap();
        assert_eq!(old, Canary);
        let old: crate::settings::UpdateChannel = toml::Value::Boolean(false).try_into().unwrap();
        assert_eq!(old, Stable);
        assert_eq!(toml::Value::try_from(Canary).unwrap(), toml::Value::Boolean(true));
        assert_eq!(toml::Value::try_from(Stable).unwrap(), toml::Value::Boolean(false));
        assert_eq!(toml::Value::try_from(Nightly).unwrap().as_str(), Some("nightly"));
        // the default of the setting is Stable
        assert_eq!(crate::settings::Settings::default().beta_updates, Stable);
        // version order across channels: a nightly of the next version beats this version's beta and release, and a
        // channel switch never offers a downgrade because only a strictly newer version is an update
        assert!(newer_than_waiting("1.4.0-nightly.20261218.abc1234", "1.3.0"));
        assert!(newer_than_waiting("1.3.0", "1.3.0-beta.2"));
        assert!(!newer_than_waiting("1.3.0", "1.4.0-nightly.20261218.abc1234"));
    }

    #[test]
    fn coffee_strip_now_and_then() {
        let now = chrono::Utc::now().timestamp_millis();
        let mut s = crate::settings::Settings::default();
        // (a copy that does not run in the background: its count of starts always moved)
        s.run_in_background = false;
        s.star_asked = true;
        s.first_start_ms = now - 15 * DAY_MS;
        s.starts = 39;
        assert!(!donate_due(&s)); // too few starts
        s.starts = 40;
        assert!(donate_due(&s));
        s.first_start_ms = now - 13 * DAY_MS;
        assert!(!donate_due(&s)); // not two weeks yet
        s.first_start_ms = now - 15 * DAY_MS;
        donate_answered(&mut s, false);
        assert!(!donate_due(&s) && s.donate_seen == 1); // "later": a month away
        s.donate_next_ms = now - 1;
        assert!(donate_due(&s));
        donate_answered(&mut s, true);
        assert!(s.donate_next_ms - now >= 119 * DAY_MS); // after a coffee: four months
        s.donate_next_ms = 0;
        s.donate_never = true;
        assert!(!donate_due(&s));
        // never together with the star strip
        let mut t = crate::settings::Settings::default();
        t.first_start_ms = now - 15 * DAY_MS;
        t.starts = 50;
        assert!(star_due(&t) && !donate_due(&t));
    }

    #[test]
    fn star_strip_waits_a_week_and_30_starts() {
        let now = chrono::Utc::now().timestamp_millis();
        let week = 7 * 24 * 3600 * 1000;
        let mut s = crate::settings::Settings::default();
        assert!(!star_due(&s)); // never started
        s.first_start_ms = now - week - 1;
        s.starts = 29;
        assert!(!star_due(&s));
        s.starts = 30;
        assert!(star_due(&s));
        s.first_start_ms = now - week + 60_000;
        assert!(!star_due(&s)); // not a week yet
        s.first_start_ms = now - week - 1;
        s.star_asked = true;
        assert!(!star_due(&s));
    }
}

#[cfg(test)]
mod delta_tests {
    use super::deltas_are_the_smaller_download;

    const MB: u64 = 1024 * 1024;

    /// With the sizes of our own releases (0.7.2 to 0.8.0: deltas of 10.0, 9.6, 9.7, 10.0 and 11.5 MB, a full package of 38.8 MB).
    #[test]
    fn deltas_are_taken_only_while_they_are_less_to_download() {
        let full = 388 * MB / 10;
        let chain = [115 * MB / 10, 100 * MB / 10, 97 * MB / 10, 96 * MB / 10, 100 * MB / 10];
        assert!(deltas_are_the_smaller_download(&chain[..1], full), "one release behind: 11.5 MB");
        assert!(deltas_are_the_smaller_download(&chain[..2], full), "two behind: 21.5 MB");
        assert!(deltas_are_the_smaller_download(&chain[..3], full), "three behind: 31.2 MB");
        assert!(!deltas_are_the_smaller_download(&chain[..4], full), "four behind: 40.8 MB is more than the full package");
        assert!(!deltas_are_the_smaller_download(&chain, full));
    }

    #[test]
    fn nothing_to_chain_or_an_unknown_size_means_the_full_package() {
        assert!(!deltas_are_the_smaller_download(&[], 40 * MB));
        assert!(!deltas_are_the_smaller_download(&[5 * MB], 0), "a feed that does not tell the full package's size");
        assert!(deltas_are_the_smaller_download(&[0], 40 * MB), "a delta of unknown size is still tried: Velopack falls back by itself");
        assert!(!deltas_are_the_smaller_download(&[u64::MAX, 1], u64::MAX), "no overflow");
        assert!(!deltas_are_the_smaller_download(&[40 * MB], 40 * MB), "the same size: the full package, which needs no patching");
    }
}

#[cfg(test)]
mod start_apply_tests {
    use super::applies_update_at_start;

    /// A waiting update is applied when the user opens rustyfiles, and never by a process started behind the user's back.
    #[test]
    fn only_a_start_the_user_means_applies_a_waiting_update() {
        for open in [None, Some(r"C:\Users\x\Documents"), Some("D:\\"), Some("report.pdf"), Some("--settings=dock/dock"), Some("--settings=system/diagnostics#action:speed_test")] {
            assert!(applies_update_at_start(open, false, Some("1.2.2"), None), "{open:?}");
            assert!(!applies_update_at_start(open, true, Some("1.2.2"), None), "{open:?} inside a package: the new version would land in its private folder");
            // Later on the card put this version off (issue 2076): it waits for the Restart button
            assert!(!applies_update_at_start(open, false, Some("1.2.2"), Some("1.2.2")), "{open:?} put off with Later");
            // a newer version than the one put off was never dismissed
            assert!(applies_update_at_start(open, false, Some("1.2.3"), Some("1.2.2")), "{open:?} newer than the dismissed one");
        }
        for side in ["--pick", "--dock", "--shell", "--quick-search", "--no-window", "--update-splash", "--bar-preview", "--shell-probe", "--veloapp-updated", "--veloapp-obsolete", "--open-with-folder"] {
            assert!(!applies_update_at_start(Some(side), false, Some("1.2.2"), None), "{side}");
        }
        // a Fonts / Control Panel start is handed to Explorer and this process ends: applying there killed the dock and
        // Velopack restarted with the same argument (issue 6154)
        for place in [
            r"::{26EE0668-A00A-44D7-9371-BEB064C98683}\1\Fonts",
            "::{26EE0668-A00A-44D7-9371-BEB064C98683}",
            "shell:Fonts",
            "Shell:ControlPanelFolder",
        ] {
            assert!(!applies_update_at_start(Some(place), false, Some("1.2.2"), None), "{place}");
        }
    }
}

#[cfg(test)]
mod important_tests {
    use super::{IMPORTANT_MARK, any_important, version_parts};

    #[test]
    fn versions_are_read_as_numbers() {
        assert_eq!(version_parts("v0.8.7"), Some((0, 8, 7)));
        assert_eq!(version_parts("0.10.0-beta.2"), Some((0, 10, 0)));
        assert_eq!(version_parts("0.8"), None);
        assert!(version_parts("0.10.0") > version_parts("0.9.12"), "numbers, not text");
    }

    #[test]
    fn an_update_is_important_when_a_release_on_the_way_is_marked() {
        let notes = |important: bool| if important { format!("## Fixed\n{IMPORTANT_MARK}\n- the dock") } else { "## Fixed\n- a typo".to_string() };
        let rel = |tag: &str, imp: bool| (tag.to_string(), notes(imp));
        let list = vec![rel("v0.8.9", false), rel("v0.8.8", false), rel("v0.8.7", true), rel("v0.8.6", false)];
        assert!(any_important(&list, "0.8.6", "0.8.9"), "0.8.7 is on the way from 0.8.6 to 0.8.9");
        assert!(any_important(&list, "0.8.6", "0.8.7"));
        assert!(!any_important(&list, "0.8.7", "0.8.9"), "already past the important one");
        assert!(!any_important(&list, "0.8.5", "0.8.6"), "the important one is after the target");
        assert!(!any_important(&[rel("v0.8.7", false)], "0.8.6", "0.8.7"));
        assert!(!any_important(&list, "x", "0.8.9"), "an unreadable version: ordinary");
    }
}

#[cfg(test)]
mod waiting_tests {
    use super::{channel_takes, newer_than_waiting};

    /// A release that came out after an update was downloaded replaces it; the same or an older one does not (the user, 2026-12-08).
    #[test]
    fn a_newer_release_replaces_the_update_that_waits_for_the_restart() {
        assert!(newer_than_waiting("1.1.6", "1.1.5"));
        assert!(newer_than_waiting("1.2.0", "1.1.9"));
        assert!(newer_than_waiting("2.0.0", "1.10.3"));
        assert!(!newer_than_waiting("1.1.5", "1.1.5"));
        assert!(!newer_than_waiting("1.1.4", "1.1.5"));
        // a release beats its own pre-release, and pre-releases go by their numbers
        assert!(newer_than_waiting("1.1.5", "1.1.5-beta.1"));
        assert!(!newer_than_waiting("1.1.5-beta.1", "1.1.5"));
        assert!(newer_than_waiting("1.1.5-beta.2", "1.1.5-beta.1"));
        assert!(newer_than_waiting("1.1.6-beta.1", "1.1.5"));
        // the local packages' names ("-local.N") and a leading v
        assert!(newer_than_waiting("v1.1.6", "1.1.5-local.4"));
        assert!(!newer_than_waiting("1.1.5-local.3", "1.1.5-local.4"));
    }

    #[test]
    fn prerelease_identifiers_follow_semver_order() {
        assert!(newer_than_waiting("1.4.0-rc.1", "1.4.0-beta.10"));
        assert!(newer_than_waiting("1.4.0-beta.1", "1.4.0-alpha.1"));
        assert!(newer_than_waiting("1.4.0-beta.alpha", "1.4.0-beta.2"));
        assert!(newer_than_waiting("1.4.0-beta.10", "1.4.0-beta.2"));
        assert!(!newer_than_waiting("1.4.0-beta.2", "1.4.0-beta.10"));
        assert!(newer_than_waiting("1.4.0-alpha.1", "1.4.0-alpha"));
    }

    #[test]
    fn build_metadata_does_not_change_precedence() {
        assert!(!newer_than_waiting("1.4.0+newer", "1.4.0+older"));
        assert!(!newer_than_waiting(
            "1.4.0-beta.2+newer",
            "1.4.0-beta.2+older"
        ));
    }

    #[test]
    fn invalid_version_strings_are_not_considered_newer() {
        assert!(!newer_than_waiting("garbage", "1.4.0"));
        assert!(!newer_than_waiting("1.4.0", "garbage"));
        assert!(!newer_than_waiting("1.4.0-", "1.4.0-beta.1"));
    }

    #[test]
    fn the_nightly_channel_reads_both_feeds_and_takes_full_packages_only() {
        use super::{VelopackAsset, VelopackAssetFeed, is_nightly, nightly_feed, older_nightly};
        let feed = |v: &[(&str, &str)]| {
            let assets = v.iter().map(|(version, kind)| VelopackAsset { Version: version.to_string(), Type: kind.to_string(), ..Default::default() }).collect();
            Ok::<_, String>(VelopackAssetFeed { Assets: assets })
        };
        let versions = |f: Result<VelopackAssetFeed, String>| f.unwrap().Assets.into_iter().map(|a| a.Version).collect::<Vec<_>>();
        let releases = || feed(&[("1.3.5-beta.1", "Full"), ("1.3.5-beta.1", "Delta"), ("1.3.4", "Full")]);
        let nightlies = || feed(&[("1.3.5-nightly.20261227.gabc1234", "Full")]);
        assert_eq!(versions(nightly_feed(releases(), nightlies())), ["1.3.5-beta.1", "1.3.4", "1.3.5-nightly.20261227.gabc1234"]);
        assert_eq!(versions(nightly_feed(releases(), Err("offline".into()))), ["1.3.5-beta.1", "1.3.4"]);
        assert_eq!(versions(nightly_feed(Err("offline".into()), nightlies())), ["1.3.5-nightly.20261227.gabc1234"]);
        assert!(nightly_feed(Err("a".to_string()), Err("b".to_string())).is_err());
        // a nightly is newer than the betas of its version and older than the version itself
        assert!(newer_than_waiting("1.3.5-nightly.20261227.gabc1234", "1.3.5-beta.2"));
        assert!(newer_than_waiting("1.3.5", "1.3.5-nightly.20261227.gabc1234"));
        // issue 6384: a nightly from before a beta was built is not an update of it, although its version stands higher
        let built = 1_798_292_700; // 2026-12-26 13:45 UTC
        assert!(older_nightly("1.3.5-nightly.20261225.g71619f2", "1.3.5-beta.2", built));
        assert!(older_nightly("1.3.5-nightly.20261226.gabc1234", "1.3.5-beta.2", built), "the same day: the next one is surely newer");
        assert!(!older_nightly("1.3.5-nightly.20261227.gabc1234", "1.3.5-beta.2", built));
        assert!(!older_nightly("1.3.5-nightly.20261225.g71619f2", "1.3.5-nightly.20261224.gabc1234", built), "among nightlies the version's own day counts");
        // a downloaded build waits for its own channel only
        use crate::settings::UpdateChannel::{Canary, Nightly, Stable};
        let later = "1.3.5-nightly.20261227.gabc1234";
        assert!(channel_takes(Nightly, later, "1.3.4", built) && !channel_takes(Stable, later, "1.3.4", built) && !channel_takes(Canary, later, "1.3.4", built));
        assert!(channel_takes(Canary, "1.3.5-beta.3", "1.3.4", built) && !channel_takes(Stable, "1.3.5-beta.3", "1.3.4", built));
        assert!(channel_takes(Stable, "1.3.5", "1.3.4", built));
        assert!(!older_nightly("1.3.5-beta.3", "1.3.5-beta.2", built) && !older_nightly("1.3.5", "1.3.5-beta.2", built));
        assert!(is_nightly("1.3.5-nightly.20261227.gabc1234") && !is_nightly("1.3.5-beta.2") && !is_nightly("1.3.5"));
    }

    #[test]
    fn nightly_labels_keep_date_and_hash_ordering() {
        assert!(newer_than_waiting(
            "1.4.0-nightly.20261219.abc1234",
            "1.4.0-nightly.20261218.def5678"
        ));
        assert!(newer_than_waiting(
            "1.4.0-nightly.20261218.def5678",
            "1.4.0-nightly.20261218.abc1234"
        ));
        assert!(newer_than_waiting(
            "1.4.0-nightly.20261218.f123",
            "1.4.0-nightly.20261218.e999"
        ));
    }
}
