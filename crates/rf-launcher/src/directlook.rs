//! bd-explorer-rf-directlook.exe: since DirectLook runs inside bd-explorer-rf.exe (`bd-explorer-rf.exe --directlook`), this is only a few hundred KB that
//! start it there. WHY: bd-explorer-rf-directlook.exe was a second copy of the whole app (63 MB of the 77 MB Setup), a 7-line `main` over rf-app's
//! library; folding it in shrinks every download. This file keeps the name, the icon and every place that starts bd-explorer-rf-directlook.exe
//! working with no migration: the "Start with Windows" entry of DirectLook, Task Manager's startup list (it shows "DirectLook", not a
//! second "rustyfiles"), and older shortcuts. rustyfiles itself starts `bd-explorer-rf.exe --directlook` directly, not through here, so a
//! preview opened with Space waits for no extra process.

#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

use std::process::{Command, ExitCode};

/// What bd-explorer-rf.exe takes as "run DirectLook" (rf-app `look::app::DISPATCH_ARG`).
const DISPATCH_ARG: &str = "--directlook";

fn main() -> ExitCode {
    let Ok(me) = std::env::current_exe() else { return ExitCode::FAILURE };
    let app = me.with_file_name("bd-explorer-rf.exe");
    if !app.exists() {
        return ExitCode::FAILURE;
    }
    match Command::new(&app).arg(DISPATCH_ARG).args(std::env::args_os().skip(1)).spawn() {
        Ok(child) => {
            // the preview may come to the front: whoever started this asked for it
            let _ = unsafe { windows::Win32::UI::WindowsAndMessaging::AllowSetForegroundWindow(child.id()) };
            ExitCode::SUCCESS
        }
        Err(_) => ExitCode::FAILURE,
    }
}
