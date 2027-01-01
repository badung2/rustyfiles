//! Argus stays a separate child process and uses a private, disposable profile.
use std::{
    ffi::OsString,
    fs::{self, File},
    io::{self, Read, Write},
    os::windows::ffi::{OsStrExt, OsStringExt},
    os::windows::io::OwnedHandle,
    path::PathBuf,
    process::{Child, Command, Stdio},
    sync::{Arc, Mutex, atomic::{AtomicBool, Ordering}},
    time::{Duration, Instant},
};

use gpui::*;
use sha2::{Digest, Sha256};
use windows::{
    core::{BOOL, PCWSTR, w},
    Win32::{
        Foundation::{COLORREF, E_FAIL, HWND, LPARAM, HLOCAL, LocalFree},
        Security::{PSECURITY_DESCRIPTOR, SECURITY_ATTRIBUTES, Authorization::{ConvertStringSecurityDescriptorToSecurityDescriptorW, SDDL_REVISION_1}},
        Storage::FileSystem::CreateDirectoryW,
        System::{Com::{CoCreateGuid, CoTaskMemFree}, SystemInformation::GetSystemDirectoryW},
        UI::{
            HiDpi::{AreDpiAwarenessContextsEqual, GetWindowDpiAwarenessContext},
            Shell::{FOLDERID_ProgramData, KF_FLAG_DEFAULT, SHGetKnownFolderPath},
            WindowsAndMessaging::*,
        },
    },
};

const BUNDLE_DIGEST: Option<&str> = option_env!("BD_EXPLORER_EMBEDDED_ARGUS_SHA256");
const MAX_EXE_BYTES: u64 = 64 * 1024 * 1024;

fn bundle() -> Option<(PathBuf, &'static str)> {
    // The existing patched Argus build and its staging script support Windows x64.
    let sha = BUNDLE_DIGEST.filter(|s| cfg!(target_arch = "x86_64") && s.len() == 64 && s.bytes().all(|b| b.is_ascii_hexdigit()))?;
    let path = std::env::current_exe().ok()?.parent()?.join("argus").join("Argus.exe");
    path.is_file().then_some((path, sha))
}

struct PrivateDir(PathBuf);

impl PrivateDir {
    fn new() -> io::Result<(Self, String)> {
        let base = unsafe {
            let native = SHGetKnownFolderPath(&FOLDERID_ProgramData, KF_FLAG_DEFAULT, None).map_err(io::Error::other)?;
            let path = PathBuf::from(OsString::from_wide(native.as_wide()));
            CoTaskMemFree(Some(native.0.cast()));
            path
        };
        let id = unsafe { CoCreateGuid() }.map_err(io::Error::other)?.to_u128();
        let tag = format!("{id:032x}");
        let path = base.join(format!("bd-explorer-argus-{tag}"));
        let wide: Vec<_> = path.as_os_str().encode_wide().chain(Some(0)).collect();
        // Set the ACL on creation. If elevated, the non-elevated user's SID is not trusted to
        // replace the staged executable or put DLLs next to it.
        let dacl = if rf_elevate::win::is_elevated() {
            w!("O:BAD:P(A;OICI;FA;;;BA)(A;OICI;FA;;;SY)")
        } else {
            w!("D:P(A;OICI;FA;;;SY)(A;OICI;FA;;;OW)")
        };
        let mut desc = PSECURITY_DESCRIPTOR::default();
        let result = unsafe {
            ConvertStringSecurityDescriptorToSecurityDescriptorW(dacl, SDDL_REVISION_1, &mut desc, None).map_err(io::Error::other)?;
            let attrs = SECURITY_ATTRIBUTES {
                nLength: size_of::<SECURITY_ATTRIBUTES>() as u32,
                lpSecurityDescriptor: desc.0,
                bInheritHandle: false.into(),
            };
            let result = CreateDirectoryW(PCWSTR(wide.as_ptr()), Some(&attrs));
            let _ = LocalFree(Some(HLOCAL(desc.0)));
            result
        };
        result.map_err(io::Error::other)?;
        Ok((Self(path), tag))
    }
}

impl Drop for PrivateDir {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

struct OwnedArgus {
    process: Option<Child>,
    _job: Option<OwnedHandle>,
    directory: Option<PrivateDir>,
    hwnd: isize,
}

impl Drop for OwnedArgus {
    fn drop(&mut self) {
        // Stop just this instance. Waiting and removing its private profile need not hold the UI.
        if let Some(mut child) = self.process.take() {
            let _ = child.kill();
            let directory = self.directory.take();
            std::thread::spawn(move || { let _ = child.wait(); drop(directory); });
        }
    }
}

#[derive(Default)]
struct LaunchGate {
    cancelled: AtomicBool,
    process_creation: Mutex<()>,
}

impl LaunchGate {
    fn cancelled(&self) -> bool {
        self.cancelled.load(Ordering::Acquire)
    }

    fn cancel(&self) {
        self.cancelled.store(true, Ordering::Release);
        // A close can race CreateProcess. Do not return before the process has its job
        // or was stopped; file copying and window discovery never hold this lock.
        drop(self.process_creation.lock().unwrap_or_else(|e| e.into_inner()));
    }
}

fn launch(gate: &LaunchGate) -> io::Result<OwnedArgus> {
    let (source, sha) = bundle().ok_or_else(|| io::Error::new(io::ErrorKind::NotFound, "No bundled Argus"))?;
    let (dir, tag) = PrivateDir::new()?;
    let exe = dir.0.join("Argus.exe");
    let mut input = File::open(source)?.take(MAX_EXE_BYTES + 1);
    let mut staged = File::create_new(&exe)?;
    let mut hash = Sha256::new();
    let mut buf = [0u8; 32 * 1024];
    let mut bytes = 0u64;
    loop {
        if gate.cancelled() { return Err(io::ErrorKind::Interrupted.into()); }
        let n = input.read(&mut buf)?;
        if n == 0 { break; }
        bytes += n as u64;
        if bytes > MAX_EXE_BYTES { return Err(io::Error::other("Argus bundle is too large")); }
        hash.update(&buf[..n]);
        staged.write_all(&buf[..n])?;
    }
    drop(staged);
    if !sha.eq_ignore_ascii_case(&format!("{:x}", hash.finalize())) {
        return Err(io::Error::other("Bundled Argus checksum did not match"));
    }

    let roaming = dir.0.join("roaming");
    let local = dir.0.join("local");
    let identifier = format!("dev.argus.taskmanager.bd-explorer.{tag}");
    let settings = roaming.join(&identifier);
    fs::create_dir_all(&settings)?;
    fs::create_dir_all(&local)?;
    fs::write(settings.join("settings.json"), r#"{"onboarding":999,"seenVersion":"0.10.1","closeToTray":false,"trayVisible":false,"trayCard":false,"hotkeyEnabled":false,"updateCheck":false,"updateNotify":false}"#)?;
    let mut system = [0u16; 32768];
    let len = unsafe { GetSystemDirectoryW(Some(&mut system)) } as usize;
    if len == 0 || len >= system.len() { return Err(io::Error::other("Windows system path unavailable")); }
    let creation = gate.process_creation.lock().unwrap_or_else(|e| e.into_inner());
    if gate.cancelled() { return Err(io::ErrorKind::Interrupted.into()); }
    let process = Command::new(exe)
        .args(["--identifier", &identifier, "--opaque-window", "--hidden", "--bd-explorer-embedded"])
        .current_dir(&dir.0)
        .env("PATH", OsString::from_wide(&system[..len]))
        .env("TEMP", &dir.0).env("TMP", &dir.0)
        .env("APPDATA", roaming).env("LOCALAPPDATA", local)
        .stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null())
        .spawn()?;
    let mut owned = OwnedArgus { process: Some(process), _job: None, directory: Some(dir), hwnd: 0 };
    let process = owned.process.as_mut().expect("spawned above");
    owned._job = Some(rf_win::helper::private_job(process).map_err(io::Error::other)?);
    drop(creation);
    let until = Instant::now() + Duration::from_secs(15);
    while !gate.cancelled() && Instant::now() < until && process.try_wait()?.is_none() {
        if let Some(hwnd) = process_window(process.id()) {
            owned.hwnd = hwnd;
            return Ok(owned);
        }
        std::thread::sleep(Duration::from_millis(50));
    }
    Err(io::Error::other("Argus window did not become ready"))
}

fn process_window(pid: u32) -> Option<isize> {
    unsafe extern "system" fn each(hwnd: HWND, data: LPARAM) -> BOOL {
        let (want, result) = unsafe { &mut *(data.0 as *mut (u32, Option<isize>)) };
        let mut found = 0;
        let mut class = [0u16; 64];
        unsafe {
            GetWindowThreadProcessId(hwnd, Some(&mut found));
            if found == *want {
                let len = GetClassNameW(hwnd, &mut class).max(0) as usize;
                // Argus also has a hidden GPUI helper; select only its initialized main window.
                if class.get(..len) == Some(w!("Zed::Window").as_wide())
                    && GetWindowTextLengthW(hwnd) > 0 && GetWindow(hwnd, GW_OWNER).is_err()
                {
                    *result = Some(hwnd.0 as isize);
                    return false.into();
                }
            }
        }
        true.into()
    }
    let mut data = (pid, None);
    unsafe { let _ = EnumWindows(Some(each), LPARAM((&mut data as *mut (u32, Option<isize>)) as isize)); }
    data.1
}

// The application owns one guest, not each workspace. Closing or moving a task tab
// only parks its native child; the process and its in-memory state stay intact.
struct ArgusHost(Entity<ArgusView>);
impl Global for ArgusHost {}

pub(super) fn view(cx: &mut App) -> Entity<ArgusView> {
    if let Some(host) = cx.try_global::<ArgusHost>() {
        return host.0.clone();
    }
    let view = cx.new(|_| ArgusView::default());
    cx.set_global(ArgusHost(view.clone()));
    view
}

pub(super) fn park_for(window: &Window, cx: &mut App) {
    let parent = HWND(crate::look::window::hwnd_of(window) as *mut _);
    if let Some(view) = cx.try_global::<ArgusHost>().map(|host| host.0.clone()) {
        view.update(cx, |view, _| view.park_for(parent));
    }
}

pub(super) fn stop(cx: &mut App) {
    if let Some(view) = cx.try_global::<ArgusHost>().map(|host| host.0.clone()) {
        view.update(cx, |view, _| view.stop());
    }
}

#[derive(Default)]
pub(super) struct ArgusView {
    gate: Arc<LaunchGate>,
    starting: bool,
    error: Option<io::ErrorKind>,
    guest: Option<OwnedArgus>,
    // A hidden, non-GPUI top-level HWND keeps the child alive when a host window is destroyed.
    parking: Option<HWND>,
    panel: Option<HWND>,
    target: Option<HWND>,
    visible: bool,
    placed: Option<[i32; 4]>,
}

impl ArgusView {
    fn stop(&mut self) {
        self.park();
        self.gate.cancel();
        self.guest = None;
    }

    pub(super) fn allow_in(&mut self, window: &Window, allowed: bool) {
        let parent = HWND(crate::look::window::hwnd_of(window) as *mut _);
        if !allowed {
            self.park_for(parent);
        } else if self.target != Some(parent) {
            self.park();
            self.target = Some(parent);
        }
    }

    fn park_for(&mut self, parent: HWND) {
        // Another Explorer window's render must not hide the active Argus tab.
        if self.target == Some(parent) {
            self.park();
        }
    }

    fn park(&mut self) {
        self.hide();
        self.target = None;
        self.placed = None;
        if let (Some(panel), Some(parking)) = (self.panel, self.parking) {
            unsafe {
                if GetParent(panel).ok() != Some(parking) {
                    let _ = SetParent(panel, Some(parking));
                    if GetParent(panel).ok() != Some(parking) {
                        log::warn!("Argus tab: could not park native host");
                        // Do not leave a running guest attached to a workspace
                        // that may now destroy the panel and its descendants.
                        self.guest = None;
                        self.error = Some(io::ErrorKind::Other);
                    }
                }
            }
        }
    }

    fn hide(&mut self) {
        if let Some(panel) = self.panel.filter(|_| self.visible) {
            unsafe { let _ = ShowWindow(panel, SW_HIDE); }
        }
        self.visible = false;
    }

    fn begin(&mut self, cx: &mut Context<Self>) {
        self.starting = true;
        let gate = self.gate.clone();
        cx.spawn(async move |weak, cx| {
            let result = cx.background_spawn(async move { launch(&gate) }).await;
            let _ = weak.update(cx, |self_, cx| {
                // A finished launch could be waiting for the UI thread at quit.
                // Dropping its job here stops the guest rather than re-installing it.
                if self_.gate.cancelled() {
                    self_.starting = false;
                    return;
                }
                if let Err(ref e) = result {
                    log::warn!("Argus tab: {e}");
                    self_.error = Some(e.kind());
                } else {
                    self_.guest = result.ok();
                    self_.watch(cx);
                }
                self_.starting = false;
                cx.notify();
            });
        }).detach();
    }

    fn watch(&self, cx: &mut Context<Self>) {
        cx.spawn(async move |weak, cx| {
            loop {
                cx.background_executor().timer(Duration::from_secs(1)).await;
                let alive = weak.update(cx, |view, cx| {
                    let alive = view.guest.as_mut().is_some_and(|guest| {
                        guest.process.as_mut().is_some_and(|p| matches!(p.try_wait(), Ok(None)))
                            && unsafe { IsWindow(Some(HWND(guest.hwnd as *mut _))) }.as_bool()
                    });
                    if !alive {
                        view.park();
                        view.guest = None;
                        view.error = Some(io::ErrorKind::Other);
                        cx.notify();
                    }
                    alive
                });
                if !matches!(alive, Ok(true)) { break; }
            }
        }).detach();
    }

    fn attach(&mut self, parent: HWND, child: HWND) -> windows::core::Result<()> {
        use windows::core::Error;
        unsafe {
            if parent.0.is_null() || !AreDpiAwarenessContextsEqual(
                GetWindowDpiAwarenessContext(parent), GetWindowDpiAwarenessContext(child),
            ).as_bool() {
                return Err(Error::new(E_FAIL, "Argus DPI modes differ"));
            }
            // Reparent this same-panel handle between workspaces; do not repeatedly
            // reparent or re-create the cross-process Argus window itself.
            let parking = CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, w!("STATIC"), w!(""),
                WS_POPUP | WS_CLIPCHILDREN | WS_CLIPSIBLINGS, 0, 0, 1, 1, None, None, None, None)?;
            self.parking = Some(parking);
            let panel = CreateWindowExW(WINDOW_EX_STYLE::default(), w!("STATIC"), w!(""),
                WS_CHILD | WS_CLIPCHILDREN | WS_CLIPSIBLINGS, 0, 0, 1, 1, Some(parking), None, None, None)?;
            self.panel = Some(panel);
            let style = GetWindowLongPtrW(child, GWL_STYLE) as u32;
            let chrome = (WS_POPUP | WS_CAPTION | WS_THICKFRAME | WS_SYSMENU | WS_MINIMIZEBOX | WS_MAXIMIZEBOX).0;
            SetWindowLongPtrW(child, GWL_STYLE, ((style & !chrome) | WS_CHILD.0) as isize);
            let ex = GetWindowLongPtrW(child, GWL_EXSTYLE) as u32;
            // Top-level Argus fades use WS_EX_LAYERED and a transient alpha.
            // An embedded child must be opaque even if a previous state left this bit set.
            if ex & WS_EX_LAYERED.0 != 0 {
                let _ = SetLayeredWindowAttributes(child, COLORREF(0), 255, LWA_ALPHA);
            }
            SetWindowLongPtrW(child, GWL_EXSTYLE, ((ex & !(WS_EX_APPWINDOW | WS_EX_LAYERED).0) | WS_EX_TOOLWINDOW.0) as isize);
            let _ = SetParent(child, Some(panel));
            if GetParent(child).ok() != Some(panel) {
                return Err(Error::new(E_FAIL, "Argus could not attach to the tab"));
            }
        }
        Ok(())
    }

    fn place(&mut self, bounds: Bounds<Pixels>, window: &Window) {
        let parent = HWND(crate::look::window::hwnd_of(window) as *mut _);
        if self.target != Some(parent) || self.error.is_some() { return; }
        let Some(child) = self.guest.as_ref().map(|g| HWND(g.hwnd as *mut _)) else { return };
        let px = |v: Pixels| (f32::from(v) * window.scale_factor()).round() as i32;
        let area = [px(bounds.left()), px(bounds.top()), px(bounds.right()) - px(bounds.left()), px(bounds.bottom()) - px(bounds.top())];
        if area[2] <= 0 || area[3] <= 0 {
            self.hide();
            return;
        }
        if self.panel.is_none() && let Err(e) = self.attach(parent, child) {
            log::warn!("Argus tab: {e}");
            self.park();
            self.error = Some(io::ErrorKind::Other);
            self.guest = None;
            return;
        }
        let Some(panel) = self.panel else { return };
        // Bounds are measured in the target window's own device pixels. The old
        // canvas, if still queued, was rejected by the target check above.
        unsafe {
            if GetParent(panel).ok() != Some(parent) {
                self.hide();
                let _ = SetParent(panel, Some(parent));
                if GetParent(panel).ok() != Some(parent) {
                    log::warn!("Argus tab: could not retarget native host");
                    self.park();
                    self.error = Some(io::ErrorKind::Other);
                    return;
                }
                self.placed = None;
            }
        }
        let [x, y, width, height] = area;
        unsafe {
            if self.placed != Some(area) {
                let flags = SWP_NOACTIVATE | SWP_NOZORDER;
                let frame = if self.placed.is_none() { SWP_FRAMECHANGED } else { SET_WINDOW_POS_FLAGS(0) };
                let _ = SetWindowPos(panel, None, x, y, width, height, flags);
                let _ = SetWindowPos(child, None, 0, 0, width, height, flags | SWP_ASYNCWINDOWPOS | frame);
                self.placed = Some(area);
            }
            if !self.visible {
                let _ = ShowWindowAsync(child, SW_SHOWNOACTIVATE);
                let _ = ShowWindow(panel, SW_SHOWNOACTIVATE);
                self.visible = true;
            }
        }
    }
}

impl Drop for ArgusView {
    fn drop(&mut self) {
        self.stop();
        if let Some(panel) = self.panel.take() {
            unsafe { let _ = DestroyWindow(panel); }
        }
        if let Some(parking) = self.parking.take() {
            unsafe { let _ = DestroyWindow(parking); }
        }
    }
}

impl Render for ArgusView {
    fn render(&mut self, window: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let p = crate::theme::Palette::for_window(window);
        if self.target == Some(HWND(crate::look::window::hwnd_of(window) as *mut _))
            && self.guest.is_none() && !self.starting && self.error.is_none()
        {
            self.begin(cx);
        }
        let place = cx.entity().downgrade();
        let host = canvas(
            |_, _, _| (),
            move |bounds, _, window, cx| {
                let _ = place.update(cx, |view, cx| {
                    let ready = view.error.is_none();
                    view.place(bounds, window);
                    if ready && view.error.is_some() { cx.notify(); }
                });
            },
        ).absolute().size_full();
        let ko = crate::i18n::active().code() == "ko-KR";
        let message: Option<&str> = match (self.error, ko) {
            (Some(io::ErrorKind::NotFound), true) => Some("이 설치본에는 Argus가 포함되어 있지 않아요."),
            (Some(io::ErrorKind::NotFound), false) => Some("Argus is not included in this build."),
            (Some(_), true) => Some("Argus를 열 수 없어요."),
            (Some(_), false) => Some("Could not open Argus."),
            (None, _) if self.guest.is_none() => Some(crate::t!("Yükleniyor…")),
            _ => None,
        };
        div().relative().size_full().flex().items_center().justify_center().bg(p.content_bg)
            .text_sm().text_color(p.text_secondary).children(message).child(host)
    }
}

#[cfg(test)]
mod tests {
    use super::ArgusView;
    use windows::Win32::Foundation::HWND;

    #[test]
    fn a_foreign_window_cannot_park_the_current_host() {
        // No native windows are created by this ownership-state test.
        let owner = HWND(1usize as *mut _);
        let other = HWND(2usize as *mut _);
        let mut view = ArgusView::default();
        view.target = Some(owner);
        view.placed = Some([10, 20, 100, 200]);
        view.park_for(other);
        assert_eq!(view.target, Some(owner));
        assert_eq!(view.placed, Some([10, 20, 100, 200]));
        view.park_for(owner);
        assert_eq!(view.target, None);
        assert_eq!(view.placed, None);
    }
}
