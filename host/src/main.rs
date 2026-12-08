//! KomenskyCraft – hostitelská aplikace.
//! Spouští Luanti server (VoxeLibre), WebSocket proxy pro prohlížeč a HTTPS web
//! (portál, hra, mapa, tabule, statistiky) a nabízí lokální administrační okno.

mod host;
mod web;

use std::sync::Arc;

fn main() {
    let _ = rustls::crypto::ring::default_provider().install_default();
    let state = host::AppState::new();
    let st = state.clone();
    let rt = tokio::runtime::Builder::new_multi_thread().enable_all().build().expect("tokio");
    let handle = rt.handle().clone();
    std::thread::spawn(move || {
        handle.block_on(async move { web::run(st).await });
    });
    if std::env::args().any(|a| a == "--headless") {
        // Bez okna (testy, server bez obrazovky): ukončení přes POST /api/act/quit na 127.0.0.1:8099
        let _rt = rt;
        loop {
            std::thread::sleep(std::time::Duration::from_secs(3600));
        }
    }
    gui(state, rt);
}

fn gui(state: Arc<host::AppState>, rt: tokio::runtime::Runtime) {
    use tao::event::{Event, WindowEvent};
    use tao::event_loop::{ControlFlow, EventLoopBuilder};
    use tao::window::WindowBuilder;
    use wry::WebViewBuilder;

    let event_loop = EventLoopBuilder::new().build();
    let window = WindowBuilder::new()
        .with_title("KomenskyCraft – správa serveru")
        .with_inner_size(tao::dpi::LogicalSize::new(1280.0, 820.0))
        .build(&event_loop)
        .expect("okno");
    let url = format!("http://127.0.0.1:{}/", host::ADMIN_PORT);
    // Počkáme, až admin server naslouchá.
    for _ in 0..50 {
        if std::net::TcpStream::connect(("127.0.0.1", host::ADMIN_PORT)).is_ok() {
            break;
        }
        std::thread::sleep(std::time::Duration::from_millis(100));
    }
    let _webview = WebViewBuilder::new().with_url(&url).build(&window).expect("webview");
    let mut rt = Some(rt);
    event_loop.run(move |event, _, control_flow| {
        *control_flow = ControlFlow::Wait;
        if let Event::WindowEvent { event: WindowEvent::CloseRequested, .. } = event {
            // Bezpečné ukončení: uloží svět a zastaví procesy, teprve pak skončí.
            if let Some(rt) = rt.take() {
                rt.block_on(state.shutdown_all());
            }
            *control_flow = ControlFlow::Exit;
        }
    });
}
