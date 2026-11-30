//! Native iOS interface orientation lock.
//!
//! The JavaScript side picks `auto`, `portrait` or `landscape`. iOS owns the
//! actual rotation, so the Swift plugin restricts the root view controller's
//! supported orientations and requests a geometry update. The WebView viewport
//! then rotates for real, which keeps safe areas and the existing scale wrapper
//! correct (a CSS-only fake rotation would not).

#[cfg(target_os = "ios")]
use serde::Serialize;
use tauri::{
    plugin::{Builder, TauriPlugin},
    Runtime, Webview,
};
#[cfg(target_os = "ios")]
use tauri::{plugin::PluginHandle, Manager};

#[cfg(target_os = "ios")]
tauri::ios_plugin_binding!(init_plugin_orientation);

#[cfg(target_os = "ios")]
#[derive(Clone, Serialize)]
struct SetOrientationRequest {
    mode: String,
}

#[cfg(target_os = "ios")]
struct Orientation<R: Runtime>(PluginHandle<R>);

fn validate_mode(mode: &str) -> Result<(), String> {
    match mode {
        "auto" | "portrait" | "landscape" => Ok(()),
        other => Err(format!("unsupported orientation mode: {other}")),
    }
}

/// Locks the iOS interface to the requested orientation.
///
/// Rejects when the bridge is unavailable or the system refuses the geometry
/// update, so the frontend can fall back to `auto` instead of leaving a locked
/// layout inside an unrotated viewport.
#[tauri::command]
async fn set_orientation<R: Runtime>(webview: Webview<R>, mode: String) -> Result<(), String> {
    validate_mode(&mode)?;

    #[cfg(target_os = "ios")]
    {
        let state = webview.state::<Orientation<R>>();
        state
            .0
            .run_mobile_plugin::<()>("setOrientation", SetOrientationRequest { mode })
            .map_err(|error| format!("orientation request failed: {error}"))
    }

    #[cfg(not(target_os = "ios"))]
    {
        let _ = (webview, mode);
        Err("screen orientation locking is only available on iOS".into())
    }
}

/// Initializes the orientation plugin for the iOS app shell.
pub fn init<R: Runtime>() -> TauriPlugin<R> {
    Builder::new("orientation")
        .invoke_handler(tauri::generate_handler![set_orientation])
        .setup(|app, api| {
            #[cfg(target_os = "ios")]
            {
                let handle = api.register_ios_plugin(init_plugin_orientation)?;
                app.manage(Orientation(handle));
            }
            #[cfg(not(target_os = "ios"))]
            {
                let _ = (app, api);
            }
            Ok(())
        })
        .build()
}
