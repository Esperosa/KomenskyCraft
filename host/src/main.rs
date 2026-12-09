#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]
//! KomenskyCraft – hostitelská aplikace.
//! Spouští Luanti server (VoxeLibre), WebSocket proxy pro prohlížeč a HTTPS web
//! (portál, hra, mapa, tabule, statistiky) a nabízí lokální administrační okno.

mod bundle;
mod host;
mod web;

use std::sync::Arc;

fn main() {
    // Jediná instance: pokud už administrace naslouchá, další spuštění skončí (jinak by dvě instance sdílely svět)
    if std::net::TcpStream::connect_timeout(&std::net::SocketAddr::from(([127, 0, 0, 1], host::admin_port())), std::time::Duration::from_millis(400)).is_ok() {
        std::process::exit(1);
    }
    let _ = rustls::crypto::ring::default_provider().install_default();
    let state = host::AppState::new();
    let headless = std::env::args().any(|a| a == "--headless");
    if headless && bundle::needs_extract(&state.home) {
        if let Err(e) = bundle::extract(&state.home) {
            eprintln!("Rozbalení selhalo: {e}");
        }
    }
    let st = state.clone();
    let rt = tokio::runtime::Builder::new_multi_thread().worker_threads(2).max_blocking_threads(16).enable_all().build().expect("tokio");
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

    let event_loop = EventLoopBuilder::<String>::with_user_event().build();
    let proxy = event_loop.create_proxy();
    let window = WindowBuilder::new()
        .with_title("KomenskyCraft – správa serveru")
        .with_inner_size(tao::dpi::LogicalSize::new(1280.0, 820.0))
        .build(&event_loop)
        .expect("okno");
    let url = format!("http://127.0.0.1:{}/", host::admin_port());
    let extracting = bundle::needs_extract(&state.home);
    let wait_admin = move || {
        for _ in 0..80 {
            if std::net::TcpStream::connect(("127.0.0.1", host::admin_port())).is_ok() {
                break;
            }
            std::thread::sleep(std::time::Duration::from_millis(100));
        }
    };
    let webview = if extracting {
        // První spuštění jediného EXE: rozbalení běhového prostředí (asi 130 MB) s hlášením v okně.
        let html = "<html><body style='font-family:Segoe UI,sans-serif;background:#0f1418;color:#e9eff3;display:flex;align-items:center;justify-content:center;height:100vh;margin:0'><div style='text-align:center'><div style='width:56px;height:56px;margin:0 auto 18px;border-radius:12px;background:linear-gradient(#5fae4c 0 32%,#8a5a35 32%)'></div><h2 style='margin:0 0 8px'>KomenskyCraft</h2><p style='color:#9aabb8'>Připravuji aplikaci (první spuštění, rozbalení trvá 1 až 3 minuty, podle disku a antiviru)…</p></div></body></html>";
        let wv = WebViewBuilder::new().with_html(html).build(&window).expect("webview");
        let st = state.clone();
        let px = proxy.clone();
        let u = url.clone();
        std::thread::spawn(move || {
            let r = bundle::extract(&st.home);
            wait_admin();
            let _ = px.send_event(match r {
                Ok(_) => u,
                Err(e) => format!("data:text/html,<h2>Rozbalení selhalo</h2><p>{}</p>", e.to_string().replace(' ', "%20")),
            });
        });
        wv
    } else {
        wait_admin();
        WebViewBuilder::new().with_url(&url).build(&window).expect("webview")
    };
    let mut rt = Some(rt);
    event_loop.run(move |event, _, control_flow| {
        *control_flow = ControlFlow::Wait;
        match event {
            Event::UserEvent(u) => {
                let _ = webview.load_url(&u);
            }
            Event::WindowEvent { event: WindowEvent::CloseRequested, .. } => {
                // Bezpečné ukončení: uloží svět a zastaví procesy, teprve pak skončí.
                if let Some(rt) = rt.take() {
                    rt.block_on(state.shutdown_all());
                }
                *control_flow = ControlFlow::Exit;
            }
            _ => {}
        }
    });
}
