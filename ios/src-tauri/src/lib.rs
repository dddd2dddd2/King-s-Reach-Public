#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
  #[allow(unused_mut)]
  let mut builder = tauri::Builder::default()
    .plugin(tauri_plugin_log::Builder::new().build())
    .plugin(tauri_plugin_store::Builder::new().build());

  // 原生 iOS 方向锁：让系统旋转 WebView 视口，而不是用 CSS 假旋转。
  builder = builder.plugin(tauri_plugin_orientation::init());

  builder
    .setup(|app| {
      // 原生移动端触感反馈（iOS UIImpactFeedbackGenerator / Android Vibrator）
      #[cfg(mobile)]
      app.handle().plugin(tauri_plugin_haptics::init())?;

      if cfg!(debug_assertions) {
        app.handle().plugin(
          tauri_plugin_log::Builder::default()
            .level(log::LevelFilter::Info)
            .build(),
        )?;
      }
      Ok(())
    })
    .run(tauri::generate_context!())
    .expect("error while running tauri application");
}
