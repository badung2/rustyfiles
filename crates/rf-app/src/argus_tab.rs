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
        Foundation::{COLORREF, E_FAIL, HANDLE, HWND, LPARAM, HLOCAL, LocalFree, LRESULT, POINT, RECT, WPARAM},
        Graphics::Gdi::{ClientToScreen, GetDC, GetPixel, ReleaseDC},
        Security::{PSECURITY_DESCRIPTOR, SECURITY_ATTRIBUTES, Authorization::{ConvertStringSecurityDescriptorToSecurityDescriptorW, SDDL_REVISION_1}},
        Storage::FileSystem::CreateDirectoryW,
        System::{Com::{CoCreateGuid, CoTaskMemFree}, SystemInformation::GetSystemDirectoryW},
        UI::{
            HiDpi::{AreDpiAwarenessContextsEqual, GetWindowDpiAwarenessContext},
            Input::KeyboardAndMouse::{GetFocus, SetFocus},
            Shell::{DefSubclassProc, FOLDERID_ProgramData, KF_FLAG_DEFAULT, RemoveWindowSubclass, SetWindowSubclass, SHGetKnownFolderPath},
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
    // Keep the embedded task manager free of its standalone GitHub star reminder.
    fs::write(settings.join("preferences.json"), r#"{"values":{"star.remind":false}}"#)?;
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

// Start only after the Explorer window's first frame; the user's first click can start it sooner.
pub(super) fn prewarm(cx: &mut App) {
    view(cx).update(cx, |view, cx| {
        if view.warmup_scheduled { return; }
        view.warmup_scheduled = true;
        cx.spawn(async move |weak, cx| {
            cx.background_executor().timer(Duration::from_millis(400)).await;
            let _ = weak.update(cx, |view, cx| view.begin_if_needed(cx));
        }).detach();
    });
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
    warmup_scheduled: bool,
    starting: bool,
    error: Option<io::ErrorKind>,
    guest: Option<OwnedArgus>,
    // An owned, independent popup sits ABOVE the workspace's topmost DirectComposition target.
    // The native child stays in it for the whole guest lifetime, and it is unowned when parked.
    panel: Option<HWND>,
    target: Option<HWND>,
    visible: bool,
    placed: Option<[i32; 4]>,
    theme_request: Option<HostTheme>,
    theme_sample_at: Option<Instant>,
    theme_sampling: bool,
}

const THEME_PROPERTY: PCWSTR = w!("BDExplorer.EmbeddedTheme.v1");
const THEME_VERSION: u32 = 0x0400_0000;
const THEME_ACTIVE: u32 = 0x0200_0000;
const THEME_DARK: u32 = 0x0100_0000;
const THEME_RGB: u32 = 0x00ff_ffff;
const THEME_WITNESS_PX: i32 = 2;

#[derive(Clone, Copy, PartialEq, Eq)]
struct HostTheme {
    parent: isize,
    panel: isize,
    foreground: isize,
    witness: [i32; 2],
    packet: u32,
    sample_mica: bool,
}

/// The palette's actual opaque content colour, or a neutral matte
/// approximation when the Windows backdrop is not available to sample.
fn opaque_content_rgb(content: Hsla, ground: Hsla) -> u32 {
    let content: Rgba = content.into();
    let ground: Rgba = ground.into();
    let channel = |value: f32, base: f32| ((value * content.a + base * (1. - content.a)).clamp(0., 1.) * 255.).round() as u32;
    (channel(content.r, ground.r) << 16) | (channel(content.g, ground.g) << 8) | channel(content.b, ground.b)
}

fn theme_packet(rgb: u32, dark: bool, active: bool) -> u32 {
    THEME_VERSION | (if dark { THEME_DARK } else { 0 }) | (if active { THEME_ACTIVE } else { 0 }) | (rgb & THEME_RGB)
}

fn publish_theme(panel: HWND, packet: u32) {
    unsafe {
        if GetPropW(panel, THEME_PROPERTY).0 as usize != packet as usize {
            let _ = SetPropW(panel, THEME_PROPERTY, Some(HANDLE(packet as usize as *mut _)));
        }
    }
}

/// Read just a single verified, unobscured pixel of our own uniform content
/// witness. No screen image is captured. Do this off GPUI's UI thread:
/// WindowFromPoint can send a synchronous hit-test to the workspace.
fn sample_mica(request: HostTheme) -> Option<u32> {
    let parent = HWND(request.parent as *mut _);
    let panel = HWND(request.panel as *mut _);
    let [x, y] = request.witness;
    let point = POINT { x, y };
    unsafe {
        let valid = || {
            let mut bounds = RECT::default();
            IsWindowVisible(parent).as_bool() && IsWindowVisible(panel).as_bool()
                && GetWindow(panel, GW_OWNER).ok() == Some(parent)
                && GetForegroundWindow().0 as isize == request.foreground
                && GetWindowRect(parent, &mut bounds).is_ok()
                && x >= bounds.left && x < bounds.right && y >= bounds.top && y < bounds.bottom
                && WindowFromPoint(point) == parent
        };
        if !valid() { return None; }
        let dc = GetDC(None);
        if dc.is_invalid() { return None; }
        let pixel = GetPixel(dc, x, y).0;
        let _ = ReleaseDC(None, dc);
        if pixel == u32::MAX || !valid() { return None; }
        // COLORREF packs BGR, our scalar packet is sRGB. A misplaced pixel or
        // extreme custom backdrop must never wash away the selected theme's ink.
        let r = pixel & 255;
        let g = pixel >> 8 & 255;
        let b = pixel >> 16 & 255;
        let dark = request.packet & THEME_DARK != 0;
        if (dark && r.max(g).max(b) > 128) || (!dark && r.min(g).min(b) < 160) { return None; }
        Some(r << 16 | g << 8 | b)
    }
}

// A true user click activates the owned STATIC popup. Its default window
// procedure gives keyboard focus to the popup rather than to its cross-process
// child. Move that focus to Argus only after Windows has finished activation.
const WM_ARGUS_CLICK_FOCUS: u32 = WM_APP + 1;

unsafe extern "system" fn argus_panel_proc(h: HWND, msg: u32, wp: WPARAM, lp: LPARAM, id: usize, child: usize) -> LRESULT {
    unsafe {
        if msg == WM_NCDESTROY {
            let _ = RemovePropW(h, THEME_PROPERTY);
            let _ = RemoveWindowSubclass(h, Some(argus_panel_proc), id);
        } else if msg == WM_ARGUS_CLICK_FOCUS {
            let guest = HWND(child as *mut _);
            // Discard stale requests after tab switches, hiding, window close,
            // or a click into a different application. Never activate a window
            // or forward keys while it does not already have the foreground.
            if GetForegroundWindow() == h && GetFocus() == h
                && IsWindowVisible(h).as_bool() && IsWindowVisible(guest).as_bool()
                && GetParent(guest).ok() == Some(h)
                && GetWindow(h, GW_OWNER).ok().is_some_and(|owner| !owner.0.is_null())
            {
                // The cross-thread parent/child window relationship shares input.
                let _ = SetFocus(Some(guest));
            }
            return LRESULT(0);
        }
        let result = DefSubclassProc(h, msg, wp, lp);
        if msg == WM_ACTIVATE && (wp.0 & 0xffff) == WA_CLICKACTIVE as usize {
            // WM_ACTIVATE's default procedure initially focuses the popup.
            // Queue the transfer so no cross-process focus messages are sent
            // reentrantly from inside Windows' own activation dispatch.
            let _ = PostMessageW(Some(h), WM_ARGUS_CLICK_FOCUS, WPARAM(0), LPARAM(0));
        }
        result
    }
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
        self.theme_request = None;
        self.theme_sample_at = None;
        if let Some(panel) = self.panel {
            unsafe {
                // Owned windows close with the owner. Hide and detach first so
                // that closing a workspace does not destroy the reusable guest.
                if GetWindow(panel, GW_OWNER).ok().is_some_and(|h| !h.0.is_null()) {
                    SetWindowLongPtrW(panel, GWLP_HWNDPARENT, 0);
                    if GetWindow(panel, GW_OWNER).ok().is_some_and(|h| !h.0.is_null()) {
                        log::warn!("Argus tab: could not park native host");
                        self.guest = None;
                        self.error = Some(io::ErrorKind::Other);
                    }
                }
            }
        }
    }

    fn hide(&mut self) {
        if let Some(panel) = self.panel {
            unsafe {
                if self.visible || IsWindowVisible(panel).as_bool() {
                    let _ = ShowWindow(panel, SW_HIDE);
                }
            }
        }
        self.visible = false;
    }

    fn begin_if_needed(&mut self, cx: &mut Context<Self>) {
        if self.gate.cancelled() || self.guest.is_some() || self.starting || self.error.is_some() {
            return;
        }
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
                    if alive && view.visible && view.target.is_some() {
                        // Keep the visible page's backdrop synchronized even if
                        // its owner has no other redraws (the inactive window).
                        cx.notify();
                    }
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
            // A child of the GPUI workspace is behind its topmost DComp target:
            // the window and content washes were drawn OVER Argus, leaving only
            // ~18% of its original contrast. Use the preview host's owned-popup
            // pattern instead. Keep the popup unowned and hidden until positioned.
            // Unlike a document preview, Argus needs keyboard focus on click, so
            // do not add WS_EX_NOACTIVATE; showing it still never activates it.
            let panel = CreateWindowExW(WS_EX_TOOLWINDOW, w!("STATIC"), w!(""),
                WS_POPUP | WS_CLIPCHILDREN | WS_CLIPSIBLINGS, 0, 0, 1, 1, None, None, None, None)?;
            self.panel = Some(panel);
            rf_win::glass::exclude_from_capture(panel.0 as isize, true);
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
            // Subclass only our own native host; never hook or alter the guest
            // window procedure running in another process.
            if !SetWindowSubclass(panel, Some(argus_panel_proc), 1, child.0 as usize).as_bool() {
                return Err(Error::new(E_FAIL, "Argus could not install its input focus bridge"));
            }
        }
        Ok(())
    }

    fn sync_theme(&mut self, window: &Window, cx: &mut Context<Self>) {
        if !self.visible || self.error.is_some() { return; }
        let (Some(parent), Some(panel), Some([x, y, width, height])) = (self.target, self.panel, self.placed) else { return };
        let palette = crate::theme::Palette::for_window(window);
        let foreground = unsafe { GetForegroundWindow() };
        let active = foreground == parent || foreground == panel
            || unsafe { GetAncestor(foreground, GA_ROOTOWNER) == parent };
        let ground = if palette.window_bg.a >= 0.999 { palette.window_bg } else { palette.matte().window_bg };
        let packet = theme_packet(opaque_content_rgb(palette.content_bg, ground), palette.dark, active);
        let should_sample = palette.window_bg.a < 0.999 && palette.content_bg.a < 0.999
            && matches!(crate::settings::backdrop_kind(), crate::settings::BackdropPref::Mica | crate::settings::BackdropPref::MicaAlt)
            && !crate::glass::shown(parent.0 as isize);
        let request = HostTheme {
            parent: parent.0 as isize,
            panel: panel.0 as isize,
            foreground: foreground.0 as isize,
            witness: [x + width + THEME_WITNESS_PX - 1, y + height / 2],
            packet,
            sample_mica: should_sample,
        };
        let changed = self.theme_request != Some(request);
        self.theme_request = Some(request);
        if changed {
            let old = unsafe { GetPropW(panel, THEME_PROPERTY).0 as usize as u32 };
            // Solid uses the exact shared palette. When Mica changes activation,
            // retain the last matching-polarity sample until DWM settles rather
            // than flash the fallback colour between two sampled backgrounds.
            let value = if should_sample && old & THEME_VERSION != 0 && old & THEME_DARK == packet & THEME_DARK {
                (packet & !THEME_RGB) | (old & THEME_RGB)
            } else { packet };
            publish_theme(panel, value);
        }
        if !should_sample || self.theme_sampling || (!changed && self.theme_sample_at.is_some_and(|t| t.elapsed() < Duration::from_millis(250))) {
            return;
        }
        self.theme_sampling = true;
        self.theme_sample_at = Some(Instant::now());
        cx.spawn(async move |weak, cx| {
            // Allow Windows' active/inactive Mica transition and this frame to
            // present before reading the narrow witness.
            if changed { cx.background_executor().timer(Duration::from_millis(180)).await; }
            let sampled = cx.background_spawn(async move { sample_mica(request) }).await;
            let _ = weak.update(cx, |view, cx| {
                view.theme_sampling = false;
                if view.visible && view.theme_request == Some(request)
                    && unsafe { GetForegroundWindow().0 as isize == request.foreground }
                {
                    if let Some(rgb) = sampled {
                        publish_theme(HWND(request.panel as *mut _), (request.packet & !THEME_RGB) | rgb);
                    }
                } else if view.visible {
                    // A tab change, owner transfer or resize invalidated the
                    // request while the background sample was being taken.
                    view.theme_sample_at = None;
                    cx.notify();
                }
            });
        }).detach();
    }

    fn place(&mut self, bounds: Bounds<Pixels>, window: &Window) {
        let parent = HWND(crate::look::window::hwnd_of(window) as *mut _);
        if self.target != Some(parent) || self.error.is_some() { return; }
        let Some(child) = self.guest.as_ref().map(|g| HWND(g.hwnd as *mut _)) else { return };
        let px = |v: Pixels| (f32::from(v) * window.scale_factor()).round() as i32;
        let [x, y, width, height] = [px(bounds.left()), px(bounds.top()), px(bounds.right()) - px(bounds.left()) - THEME_WITNESS_PX, px(bounds.bottom()) - px(bounds.top())];
        let mut at = POINT { x, y };
        // Unlike a WS_CHILD, the popup is positioned in physical screen
        // coordinates (also correct for a monitor with a negative origin).
        if width <= 0 || height <= 0 || unsafe {
            !IsWindowVisible(parent).as_bool() || IsIconic(parent).as_bool() || !ClientToScreen(parent, &mut at).as_bool()
        } {
            self.hide();
            self.placed = None;
            return;
        }
        let area = [at.x, at.y, width, height];
        if self.panel.is_none() && let Err(e) = self.attach(parent, child) {
            log::warn!("Argus tab: {e}");
            self.park();
            self.error = Some(io::ErrorKind::Other);
            self.guest = None;
            return;
        }
        let Some(panel) = self.panel else { return };
        // Retarget only the popup's owner, never the cross-process child or
        // its renderer. Ownership keeps its Z-order grouped with the workspace.
        unsafe {
            let already_owned = GetWindow(panel, GW_OWNER).ok() == Some(parent);
            if !already_owned {
                self.hide();
                SetWindowLongPtrW(panel, GWLP_HWNDPARENT, parent.0 as isize);
                if GetWindow(panel, GW_OWNER).ok() != Some(parent) {
                    log::warn!("Argus tab: could not retarget native popup");
                    self.park();
                    self.error = Some(io::ErrorKind::Other);
                    return;
                }
                self.placed = None;
            }
            let shown = IsWindowVisible(panel).as_bool();
            let mut rect = RECT::default();
            let positioned = GetWindowRect(panel, &mut rect).is_ok()
                && [rect.left, rect.top, rect.right - rect.left, rect.bottom - rect.top] == area;
            let owner_topmost = GetWindowLongPtrW(parent, GWL_EXSTYLE) as u32 & WS_EX_TOPMOST.0 != 0;
            let popup_topmost = GetWindowLongPtrW(panel, GWL_EXSTYLE) as u32 & WS_EX_TOPMOST.0 != 0;
            if self.placed != Some(area) || !positioned || !shown || owner_topmost != popup_topmost {
                let flags = SWP_NOACTIVATE | SWP_NOZORDER | SWP_NOOWNERZORDER;
                let frame = if self.placed.is_none() { SWP_FRAMECHANGED } else { SET_WINDOW_POS_FLAGS(0) };
                if self.placed.is_none_or(|placed| placed[2..] != area[2..]) {
                    let _ = SetWindowPos(child, None, 0, 0, width, height, flags | SWP_ASYNCWINDOWPOS | frame);
                }
                if !shown {
                    let _ = ShowWindowAsync(child, SW_SHOWNOACTIVATE);
                }
                // Like preview_host::attach_and_position: put the popup right
                // above its owner rather than raise it over another foreground app.
                let mut flags = SWP_NOACTIVATE | SWP_NOOWNERZORDER | SWP_SHOWWINDOW;
                let mut promote_temporarily = false;
                let insert_after = if already_owned && shown && owner_topmost == popup_topmost {
                    flags |= SWP_NOZORDER;
                    None
                } else {
                    let above = GetWindow(parent, GW_HWNDPREV).ok().filter(|h| !h.0.is_null());
                    match above {
                        Some(h) if h == panel && owner_topmost == popup_topmost => {
                            flags |= SWP_NOZORDER;
                            None
                        }
                        Some(h) if h != panel && (owner_topmost || GetWindowLongPtrW(h, GWL_EXSTYLE) as u32 & WS_EX_TOPMOST.0 == 0) => Some(h),
                        _ if owner_topmost => Some(HWND_TOPMOST),
                        _ => {
                            // The owner's the first ordinary window. Preserve
                            // that band even when Windows refuses HWND_TOP to a
                            // window without foreground activation.
                            flags |= SWP_NOZORDER;
                            promote_temporarily = true;
                            None
                        }
                    }
                };
                if SetWindowPos(panel, insert_after, at.x, at.y, width, height, flags).is_err() {
                    log::warn!("Argus tab: could not display native popup");
                    self.park();
                    self.error = Some(io::ErrorKind::Other);
                    return;
                }
                if promote_temporarily {
                    let flags = SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOOWNERZORDER;
                    let _ = SetWindowPos(panel, Some(HWND_TOPMOST), 0, 0, 0, 0, flags);
                    let _ = SetWindowPos(panel, Some(HWND_NOTOPMOST), 0, 0, 0, 0, flags);
                }
                self.placed = Some(area);
            }
            self.visible = IsWindowVisible(panel).as_bool();
        }
    }
}

impl Drop for ArgusView {
    fn drop(&mut self) {
        self.stop();
        if let Some(panel) = self.panel.take() {
            rf_win::glass::exclude_from_capture(panel.0 as isize, false);
            unsafe { let _ = DestroyWindow(panel); }
        }
    }
}

impl Render for ArgusView {
    fn render(&mut self, window: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let p = crate::theme::Palette::for_window(window);
        if self.target == Some(HWND(crate::look::window::hwnd_of(window) as *mut _)) {
            self.begin_if_needed(cx);
        }
        let place = cx.entity().downgrade();
        let host = canvas(
            |_, _, _| (),
            move |bounds, _, window, cx| {
                let _ = place.update(cx, |view, cx| {
                    let ready = view.error.is_none();
                    view.place(bounds, window);
                    view.sync_theme(window, cx);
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
        // The workspace content card already paints the palette. A second
        // translucent wash would make our two-pixel witness differ from files.
        div().relative().size_full().flex().items_center().justify_center()
            .text_sm().text_color(p.text_secondary).children(message).child(host)
    }
}

#[cfg(test)]
mod tests {
    use super::{ArgusView, opaque_content_rgb, theme_packet};
    use gpui::Hsla;
    use windows::Win32::Foundation::HWND;

    #[test]
    fn embedded_theme_is_opaque_and_the_packet_preserves_a_black_surface() {
        let white = Hsla::from(gpui::rgb(0xffffff));
        let black = Hsla::from(gpui::rgb(0));
        assert_eq!(opaque_content_rgb(white, black), 0xffffff);
        assert_eq!(opaque_content_rgb(Hsla { a: 0.5, ..black }, white), 0x808080);
        assert_eq!(theme_packet(0, true, false), 0x05000000);
        assert_eq!(theme_packet(0x123456, false, true), 0x06123456);
    }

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
