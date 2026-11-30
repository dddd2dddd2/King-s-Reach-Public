const COMMANDS: &[&str] = &["set_orientation"];

fn main() {
    tauri_plugin::Builder::new(COMMANDS)
        .ios_path("ios")
        .build();
}
