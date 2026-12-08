//! Stav aplikace, nastavení, certifikáty, dohled nad procesy, zálohy, metriky.

use serde::{Deserialize, Serialize};
use std::collections::VecDeque;
use std::net::IpAddr;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, RwLock};
use std::time::{Duration, Instant};

pub const ADMIN_PORT: u16 = 8099;
const CREATE_NO_WINDOW: u32 = 0x0800_0000;

#[derive(Serialize, Deserialize, Clone, Debug)]
#[serde(default)]
pub struct Settings {
    pub server_name: String,
    pub motd: String,
    pub world_name: String,
    pub seed: String,
    pub world_size: u32,
    pub difficulty: String,
    pub creative: bool,
    pub pvp: bool,
    pub mobs: bool,
    pub max_players: u32,
    pub profile: String,
    pub view_distance: u32,
    pub registration_open: bool,
    pub registration_code: String,
    pub backup_minutes: u32,
    pub backup_keep: u32,
    pub https_port: u16,
    pub http_port: u16,
    pub game_port: u16,
    pub rotate_secs: u32,
    pub announcement: String,
    pub setup_done: bool,
    pub language: String,
    pub admin_name: String,
    pub admin_display: String,
    pub whitelist: bool,
    pub time_speed: u32,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            server_name: "KomenskyCraft".into(),
            motd: "Vítejte v Komenského kraji!".into(),
            world_name: "Komenského kraj".into(),
            seed: String::new(),
            world_size: 4000,
            difficulty: "normal".into(),
            creative: false,
            pvp: false,
            mobs: true,
            max_players: 30,
            profile: "balanced".into(),
            view_distance: 10,
            registration_open: true,
            registration_code: String::new(),
            backup_minutes: 30,
            backup_keep: 8,
            https_port: 8443,
            http_port: 8080,
            game_port: 30000,
            rotate_secs: 20,
            announcement: String::new(),
            setup_done: false,
            language: "cs".into(),
            admin_name: "ucitel".into(),
            admin_display: "Učitel".into(),
            whitelist: false,
            time_speed: 72,
        }
    }
}

#[derive(Serialize, Clone, Debug)]
pub struct IpInfo {
    pub ip: String,
    pub name: String,
    pub virtual_adapter: bool,
}

#[derive(Serialize, Clone, Default, Debug)]
pub struct Sample {
    pub t: i64,
    pub cpu: f32,
    pub mem_used: u64,
    pub mem_total: u64,
    pub net_rx: u64,
    pub net_tx: u64,
    pub srv_cpu: f32,
    pub srv_mem: u64,
    pub players: u32,
    pub lag_ms: f32,
    pub disk_free: u64,
}

pub struct AppState {
    pub home: PathBuf,
    pub runtime: PathBuf,
    pub data: PathBuf,
    pub settings: RwLock<Settings>,
    pub ips: RwLock<Vec<IpInfo>>,
    pub selected_ip: RwLock<Option<String>>,
    pub desired_running: Mutex<bool>,
    pub luanti: tokio::sync::Mutex<Option<tokio::process::Child>>,
    pub proxy: tokio::sync::Mutex<Option<tokio::process::Child>>,
    pub started_at: Mutex<Option<Instant>>,
    pub crashes: Mutex<u32>,
    pub last_event: Mutex<String>,
    pub metrics: Mutex<VecDeque<Sample>>,
    pub last_backup: Mutex<Option<String>>,
    pub tls: tokio::sync::Mutex<Option<axum_server::tls_rustls::RustlsConfig>>,
}

impl AppState {
    pub fn new() -> Arc<Self> {
        let exe_dir = std::env::current_exe().ok().and_then(|p| p.parent().map(|p| p.to_path_buf())).unwrap_or_else(|| PathBuf::from("."));
        // Domov: KC_HOME > složka s EXE, pokud je tam runtime (přenosný ZIP) > %LOCALAPPDATA%\KomenskyCraft (jediný EXE) > složka s EXE
        let home = if let Ok(h) = std::env::var("KC_HOME") {
            PathBuf::from(h)
        } else if exe_dir.join("runtime/luanti").exists() || !crate::bundle::has_payload() {
            exe_dir
        } else {
            std::env::var("LOCALAPPDATA").map(|l| PathBuf::from(l).join("KomenskyCraft")).unwrap_or(exe_dir)
        };
        let _ = std::fs::create_dir_all(&home);
        let runtime = home.join("runtime");
        let data = home.join("data");
        let _ = std::fs::create_dir_all(data.join("logs"));
        let _ = std::fs::create_dir_all(data.join("backups"));
        let settings = std::fs::read_to_string(data.join("config.json"))
            .ok()
            .and_then(|s| serde_json::from_str(&s).ok())
            .unwrap_or_default();
        Arc::new(Self {
            home,
            runtime,
            data,
            settings: RwLock::new(settings),
            ips: RwLock::new(vec![]),
            selected_ip: RwLock::new(None),
            desired_running: Mutex::new(false),
            luanti: tokio::sync::Mutex::new(None),
            proxy: tokio::sync::Mutex::new(None),
            started_at: Mutex::new(None),
            crashes: Mutex::new(0),
            last_event: Mutex::new(String::new()),
            metrics: Mutex::new(VecDeque::new()),
            last_backup: Mutex::new(None),
            tls: tokio::sync::Mutex::new(None),
        })
    }

    pub fn event(&self, msg: impl Into<String>) {
        let m = msg.into();
        let line = format!("{} {}\n", chrono::Local::now().format("%Y-%m-%d %H:%M:%S"), m);
        let _ = std::fs::OpenOptions::new().create(true).append(true).open(self.data.join("logs/host.log")).and_then(|mut f| {
            use std::io::Write;
            f.write_all(line.as_bytes())
        });
        *self.last_event.lock().unwrap() = m;
    }

    pub fn save_settings(&self) {
        let s = self.settings.read().unwrap().clone();
        let _ = std::fs::write(self.data.join("config.json"), serde_json::to_string_pretty(&s).unwrap());
    }

    pub fn world_dir(&self) -> PathBuf {
        self.data.join("world")
    }

    pub fn stats_path(&self) -> PathBuf {
        self.world_dir().join("kc/stats.json")
    }

    pub fn lan_ip(&self) -> String {
        if let Some(ip) = self.selected_ip.read().unwrap().clone() {
            return ip;
        }
        self.ips.read().unwrap().first().map(|i| i.ip.clone()).unwrap_or_else(|| "127.0.0.1".into())
    }

    // ------------------------------------------------------------------ síť
    pub fn detect_ips() -> Vec<IpInfo> {
        let mut v: Vec<IpInfo> = if_addrs::get_if_addrs()
            .unwrap_or_default()
            .into_iter()
            .filter_map(|i| match i.ip() {
                IpAddr::V4(ip) if !ip.is_loopback() && !ip.is_link_local() => {
                    let n = i.name.to_lowercase();
                    let virt = ["vethernet", "vmware", "virtualbox", "vbox", "wsl", "hyper-v", "docker", "loopback", "tailscale", "zerotier", "default switch", "vpn"]
                        .iter()
                        .any(|k| n.contains(k));
                    Some(IpInfo { ip: ip.to_string(), name: i.name, virtual_adapter: virt })
                }
                _ => None,
            })
            .collect();
        v.sort_by_key(|i| (i.virtual_adapter, !i.ip.starts_with("192.168.")));
        v
    }

    // ------------------------------------------------------------------ certifikáty
    /// Vytvoří (jednou) lokální certifikační autoritu a certifikát serveru pro aktuální IP.
    pub fn ensure_certs(&self) -> anyhow::Result<bool> {
        use rcgen::*;
        let dir = self.data.join("certs");
        std::fs::create_dir_all(&dir)?;
        let ca_key_path = dir.join("ca.key");
        let ca_crt_path = dir.join("ca.crt");
        let ca_key = if ca_key_path.exists() {
            KeyPair::from_pem(&std::fs::read_to_string(&ca_key_path)?)?
        } else {
            let k = KeyPair::generate()?;
            std::fs::write(&ca_key_path, k.serialize_pem())?;
            k
        };
        let mut ca_params = CertificateParams::new(vec![])?;
        ca_params.distinguished_name.push(DnType::CommonName, "KomenskyCraft Local CA");
        ca_params.is_ca = IsCa::Ca(BasicConstraints::Unconstrained);
        ca_params.key_usages = vec![KeyUsagePurpose::KeyCertSign, KeyUsagePurpose::CrlSign];
        ca_params.not_before = rcgen::date_time_ymd(2024, 1, 1);
        ca_params.not_after = rcgen::date_time_ymd(2044, 1, 1);
        let ca_cert = ca_params.self_signed(&ca_key)?;
        if !ca_crt_path.exists() {
            std::fs::write(&ca_crt_path, ca_cert.pem())?;
        }
        // Certifikát serveru: všechny IPv4 + localhost.
        let mut ips: Vec<String> = self.ips.read().unwrap().iter().map(|i| i.ip.clone()).collect();
        ips.sort();
        let ips_file = dir.join("ips.txt");
        let want = ips.join(",");
        let changed = std::fs::read_to_string(&ips_file).map(|s| s != want).unwrap_or(true) || !dir.join("server.crt").exists();
        if changed {
            let mut p = CertificateParams::new(vec![])?;
            p.distinguished_name.push(DnType::CommonName, "KomenskyCraft");
            let mut sans = vec![SanType::DnsName("localhost".try_into()?), SanType::DnsName("komenskycraft.local".try_into()?), SanType::IpAddress("127.0.0.1".parse()?)];
            for ip in &ips {
                if let Ok(a) = ip.parse() {
                    sans.push(SanType::IpAddress(a));
                }
            }
            p.subject_alt_names = sans;
            p.extended_key_usages = vec![ExtendedKeyUsagePurpose::ServerAuth];
            p.not_before = rcgen::date_time_ymd(2024, 1, 1);
            p.not_after = rcgen::date_time_ymd(2034, 1, 1);
            let key = KeyPair::generate()?;
            let cert = p.signed_by(&key, &ca_cert, &ca_key)?;
            std::fs::write(dir.join("server.crt"), format!("{}{}", cert.pem(), ca_cert.pem()))?;
            std::fs::write(dir.join("server.key"), key.serialize_pem())?;
            std::fs::write(&ips_file, want)?;
        }
        Ok(changed)
    }

    // ------------------------------------------------------------------ svět a server
    fn write_server_conf(&self) {
        let s = self.settings.read().unwrap().clone();
        let (send_dist, step) = match s.profile.as_str() {
            "weak" => (6, 0.12),
            "strong" => (12, 0.09),
            _ => (8, 0.1),
        };
        let view = s.view_distance.clamp(4, 16).min(if s.profile == "weak" { 8 } else { 16 });
        let mut c = String::new();
        let mut kv = |k: &str, v: String| c.push_str(&format!("{k} = {v}\n"));
        kv("port", s.game_port.to_string());
        kv("bind_address", "0.0.0.0".into());
        kv("server_announce", "false".into());
        kv("server_name", s.server_name.clone());
        kv("motd", s.motd.clone());
        kv("max_users", s.max_players.to_string());
        kv("creative_mode", s.creative.to_string());
        kv("enable_damage", "true".into());
        kv("enable_pvp", "true".into()); // PvP řídí mod kc_games (hry, týmy, nastavení survival PvP)
        kv("mobs_spawn", s.mobs.to_string());
        kv("mcl_difficulty", match s.difficulty.as_str() { "peaceful" => "0", "easy" => "1", "hard" => "3", _ => "2" }.into());
        kv("default_privs", "interact,shout,home".into());
        kv("mapgen_limit", s.world_size.clamp(2500, 31000).to_string()); // lobby a arény leží kolem x,z=1500..2100
        if !s.seed.trim().is_empty() {
            kv("fixed_map_seed", s.seed.trim().to_string());
        }
        kv("time_speed", s.time_speed.to_string());
        kv("max_block_send_distance", view.min(send_dist.max(view)).to_string());
        kv("dedicated_server_step", step.to_string());
        let (gen_dist, emerge) = match s.profile.as_str() { "weak" => (4, 1), "strong" => (8, 4), _ => (5, 2) };
        kv("max_block_generate_distance", gen_dist.to_string());
        kv("num_emerge_threads", emerge.to_string());
        // Zátěž hlavního vlákna: limity mobů, částic a aktivního dosahu podle profilu
        let (cap_total, cap_player, active, rain) = match s.profile.as_str() {
            "weak" => (80, 20, 24, 150),
            "strong" => (300, 60, 48, 400),
            _ => (140, 30, 32, 250),
        };
        kv("mcl_mob_cap_total", cap_total.to_string());
        kv("mcl_mob_cap_hostile", (cap_total * 6 / 10).to_string());
        kv("mcl_mob_cap_non_hostile", (cap_total * 6 / 10).to_string());
        kv("mcl_mob_cap_player", cap_player.to_string());
        kv("mcl_mob_active_range", active.to_string());
        kv("mcl_weather_rain_particles", rain.to_string());
        kv("mcl_weather_thunder_particles", (rain * 2).to_string());
        kv("mcl_weather_snow_particles", (rain / 2).to_string());
        kv("max_objects_per_block", "48".into());
        kv("active_block_range", match s.profile.as_str() { "weak" => "2", "strong" => "3", _ => "2" }.into());
        kv("emergequeue_limit_total", "512".into());
        kv("emergequeue_limit_diskonly", "128".into());
        kv("server_unload_unused_data_timeout", "120".into());
        kv("server_map_save_interval", "30".into());
        kv("max_packets_per_iteration", "2048".into());
        kv("enable_ipv6", "false".into());
        kv("disallow_empty_password", "true".into());
        kv("csm_restriction_flags", "62".into());
        kv("deprecated_lua_api_handling", "log".into());
        let _ = std::fs::write(self.data.join("server.conf"), c);
    }

    pub fn ensure_world(&self) -> anyhow::Result<()> {
        let w = self.world_dir();
        std::fs::create_dir_all(w.join("worldmods"))?;
        if !w.join("world.mt").exists() {
            std::fs::write(
                w.join("world.mt"),
                "gameid = voxelibre\nbackend = sqlite3\nplayer_backend = sqlite3\nauth_backend = sqlite3\nmod_storage_backend = sqlite3\nworld_name = KomenskyCraft\n",
            )?;
        }
        // Mody KomenskyCraft (kc_core, kc_games, …) se při každém startu obnoví z dodané verze.
        let mods_src = self.runtime.join("mods");
        if let Ok(rd) = std::fs::read_dir(&mods_src) {
            for e in rd.flatten() {
                if e.path().is_dir() {
                    let dst = w.join("worldmods").join(e.file_name());
                    let _ = std::fs::remove_dir_all(&dst);
                    copy_dir(&e.path(), &dst)?;
                }
            }
        }
        std::fs::create_dir_all(w.join("kc"))?;
        let s = self.settings.read().unwrap().clone();
        let cfg = serde_json::json!({
            "registration_code": s.registration_code,
            "registration_open": s.registration_open,
            "pvp": s.pvp,
        });
        std::fs::write(w.join("kc/config.json"), cfg.to_string())?;
        let _ = std::fs::remove_file(w.join("kc/stop.flag"));
        Ok(())
    }

    fn hide(cmd: &mut tokio::process::Command) {
        #[cfg(windows)]
        {
            cmd.creation_flags(CREATE_NO_WINDOW);
        }
        let _ = cmd;
    }

    pub async fn start_all(self: &Arc<Self>) -> anyhow::Result<()> {
        self.ensure_world()?;
        self.write_server_conf();
        self.ensure_certs()?;
        // příznak nastavíme až po přípravě, aby dohled nespouštěl server s rozpracovanou konfigurací
        *self.desired_running.lock().unwrap() = true;
        if let Err(e) = async {
            self.start_luanti().await?;
            self.start_proxy().await
        }
        .await
        {
            *self.desired_running.lock().unwrap() = false;
            return Err(e);
        }
        *self.started_at.lock().unwrap() = Some(Instant::now());
        self.event("Server spuštěn");
        Ok(())
    }

    async fn start_luanti(&self) -> anyhow::Result<()> {
        let mut g = self.luanti.lock().await;
        if let Some(c) = g.as_mut() {
            if c.try_wait()?.is_none() {
                return Ok(());
            }
        }
        let exe = self.runtime.join("luanti/bin/luanti.exe");
        anyhow::ensure!(exe.exists(), "Chybí {}", exe.display());
        let mut cmd = tokio::process::Command::new(exe);
        cmd.current_dir(self.runtime.join("luanti/bin"))
            .args(["--server", "--config"])
            .arg(self.data.join("server.conf"))
            .arg("--world")
            .arg(self.world_dir())
            .args(["--gameid", "voxelibre", "--logfile"])
            .arg(self.data.join("logs/luanti.log"))
            .stdout(std::process::Stdio::null())
            .stderr(std::process::Stdio::null())
            .stdin(std::process::Stdio::null());
        Self::hide(&mut cmd);
        *g = Some(cmd.spawn()?);
        Ok(())
    }

    async fn start_proxy(&self) -> anyhow::Result<()> {
        let mut g = self.proxy.lock().await;
        if let Some(c) = g.as_mut() {
            if c.try_wait()?.is_none() {
                return Ok(());
            }
        }
        let exe = self.runtime.join("lwproxy.exe");
        anyhow::ensure!(exe.exists(), "Chybí {}", exe.display());
        let certs = self.data.join("certs");
        let toml = format!(
            "[[serve]]
protocol = \"wss\"\nbind_address = \"0.0.0.0:7778\"\ntls_cert = \"{}\"\ntls_key = \"{}\"\n\n[invite]\n\n[http_proxy]\nallowed_hosts = []\n",
            certs.join("server.crt").to_string_lossy().replace('\\', "/"),
            certs.join("server.key").to_string_lossy().replace('\\', "/"),
        );
        let cfg = self.data.join("proxy.toml");
        std::fs::write(&cfg, toml)?;
        let port = self.settings.read().unwrap().game_port;
        let mut allow: Vec<String> = self.ips.read().unwrap().iter().map(|i| format!("{}:{}", i.ip, port)).collect();
        allow.push(format!("127.0.0.1:{port}"));
        let mut cmd = tokio::process::Command::new(exe);
        cmd.arg("--config")
            .arg(&cfg)
            .env("LWPROXY_ALLOW", allow.join(","))
            .env("RUST_LOG", "warn")
            .stdout(std::process::Stdio::null())
            .stderr(std::process::Stdio::null())
            .stdin(std::process::Stdio::null());
        Self::hide(&mut cmd);
        *g = Some(cmd.spawn()?);
        Ok(())
    }

    /// Požádá mod o bezpečné vypnutí (uloží svět); po 25 s proces ukončí násilím.
    pub async fn stop_luanti(&self) {
        let flag = self.world_dir().join("kc/stop.flag");
        let mut g = self.luanti.lock().await;
        if let Some(child) = g.as_mut() {
            let _ = std::fs::write(&flag, "1");
            for _ in 0..50 {
                if matches!(child.try_wait(), Ok(Some(_))) {
                    break;
                }
                tokio::time::sleep(Duration::from_millis(500)).await;
            }
            if matches!(child.try_wait(), Ok(None)) {
                let _ = child.kill().await;
                self.event("Server nereagoval a byl ukončen násilně");
            }
        }
        *g = None;
        let _ = std::fs::remove_file(&flag);
    }

    pub async fn stop_all(&self) {
        *self.desired_running.lock().unwrap() = false;
        self.stop_luanti().await;
        if let Some(c) = self.proxy.lock().await.as_mut() {
            let _ = c.kill().await;
        }
        *self.proxy.lock().await = None;
        *self.started_at.lock().unwrap() = None;
        self.event("Server zastaven");
    }

    pub async fn restart(self: &Arc<Self>) -> anyhow::Result<()> {
        self.stop_all().await;
        self.start_all().await
    }

    pub async fn shutdown_all(&self) {
        self.stop_all().await;
    }

    pub async fn luanti_pid(&self) -> Option<u32> {
        self.luanti.lock().await.as_ref().and_then(|c| c.id())
    }

    pub async fn is_running(&self) -> bool {
        match self.luanti.lock().await.as_mut() {
            Some(c) => matches!(c.try_wait(), Ok(None)),
            None => false,
        }
    }

    // ------------------------------------------------------------------ příkazy do modu
    /// Pošle příkaz modu; vrací false, pokud server neběží (příkaz se nezapíše, aby se neprovedl až po dalším startu).
    pub fn mod_cmd(&self, v: serde_json::Value) -> bool {
        use std::io::Write;
        let running = match self.luanti.try_lock() {
            Ok(mut g) => g.as_mut().map(|c| matches!(c.try_wait(), Ok(None))).unwrap_or(false),
            Err(_) => true, // právě se startuje/zastavuje; zámek drží jiná operace
        };
        if !running && v["cmd"] != "save" {
            return false;
        }
        let p = self.world_dir().join("kc/cmd.queue");
        if let Ok(mut f) = std::fs::OpenOptions::new().create(true).append(true).open(p) {
            let _ = writeln!(f, "{}", v);
            return true;
        }
        false
    }

    /// Stav miniher (kc/game.json) z modu kc_games.
    pub fn read_game(&self) -> serde_json::Value {
        std::fs::read_to_string(self.world_dir().join("kc/game.json"))
            .ok()
            .and_then(|s| serde_json::from_str(&s).ok())
            .map(|mut v: serde_json::Value| {
                // Lua zapisuje prázdné pole jako null – webu vracíme vždy pole
                for k in ["players", "alive", "teams", "queue", "board", "scores", "kits", "team_assign", "team_defs"] {
                    if v.get(k).map(|x| x.is_null()).unwrap_or(true) {
                        v[k] = serde_json::json!([]);
                    }
                }
                v
            })
            .unwrap_or_else(|| serde_json::json!({"state": "idle", "players": [], "alive": [], "teams": [], "queue": [], "board": [], "scores": []}))
    }

    /// Veřejná data: jen to, co smí vidět hráči (kdo je online, stav her, PvP tabulky).
    /// Osobní statistiky (těžba, stavění, čas, mince, smrti) jsou jen v administraci.
    pub fn read_public(&self) -> serde_json::Value {
        let st = self.read_stats();
        let game = self.read_game();
        let players: Vec<serde_json::Value> = st["players"].as_array().cloned().unwrap_or_default().into_iter()
            .map(|p| serde_json::json!({"name": p["name"], "x": p["x"], "y": p["y"], "z": p["z"]})).collect();
        let g = |k: &str| game.get(k).cloned().unwrap_or(serde_json::Value::Null);
        let in_game = matches!(game["state"].as_str(), Some("countdown") | Some("running") | Some("roundend"));
        let strip = |v: serde_json::Value| -> serde_json::Value {
            if !in_game {
                return v;
            }
            let mut v = v;
            if let Some(a) = v.as_array_mut() {
                for p in a.iter_mut() {
                    if let Some(o) = p.as_object_mut() {
                        for k in ["x", "y", "z"] {
                            o.remove(k);
                        }
                    }
                }
            }
            v
        };
        serde_json::json!({
            "online": st["online"], "players": strip(serde_json::Value::Array(players)), "tod": st["tod"], "spawn": st["spawn"], "uptime": st["uptime"],
            "game": {
                "state": g("state"), "mode": g("mode"), "arena": g("arena"), "arena_name": g("arena_name"), "kit_name": g("kit_name"),
                "round": g("round"), "rounds": g("rounds"), "time_left": g("time_left"), "countdown": g("countdown"),
                "border_r": g("border_r"), "border_r0": g("border_r0"), "center": g("center"), "alive": g("alive"),
                "players": g("players"), "teams": g("teams"), "queue": g("queue"), "scores": g("scores"), "winner": g("winner"), "last": g("last"),
            },
            "pvp_board": g("board"),
        })
    }

    pub fn read_stats(&self) -> serde_json::Value {
        let mut v: serde_json::Value = std::fs::read_to_string(self.stats_path())
            .ok()
            .and_then(|s| serde_json::from_str(&s).ok())
            .unwrap_or_else(|| serde_json::json!({}));
        for k in ["players", "board"] {
            if v.get(k).map(|x| x.is_null()).unwrap_or(true) {
                v[k] = serde_json::json!([]);
            }
        }
        v
    }

    // ------------------------------------------------------------------ zálohy
    pub fn backup_now(&self) -> anyhow::Result<String> {
        self.mod_cmd(serde_json::json!({"cmd": "save"}));
        std::thread::sleep(Duration::from_millis(1500));
        let name = format!("svet-{}.zip", chrono::Local::now().format("%Y%m%d-%H%M%S"));
        let out = self.data.join("backups").join(&name);
        let world = self.world_dir();
        let tmp = self.data.join("backups/.tmp");
        let _ = std::fs::remove_dir_all(&tmp);
        std::fs::create_dir_all(&tmp)?;
        // SQLite soubory kopírujeme konzistentně přes online backup API.
        for e in std::fs::read_dir(&world)? {
            let p = e?.path();
            if p.extension().map(|x| x == "sqlite").unwrap_or(false) {
                let dst = tmp.join(p.file_name().unwrap());
                let src = rusqlite::Connection::open_with_flags(&p, rusqlite::OpenFlags::SQLITE_OPEN_READ_ONLY)?;
                let mut dc = rusqlite::Connection::open(&dst)?;
                let b = rusqlite::backup::Backup::new(&src, &mut dc)?;
                b.run_to_completion(256, Duration::from_millis(5), None)?;
            }
        }
        let file = std::fs::File::create(&out)?;
        let mut zw = zip::ZipWriter::new(file);
        let opts = zip::write::SimpleFileOptions::default().compression_method(zip::CompressionMethod::Deflated);
        for ent in walkdir::WalkDir::new(&world).into_iter().filter_map(|e| e.ok()).filter(|e| e.file_type().is_file()) {
            let rel = ent.path().strip_prefix(&world)?.to_string_lossy().replace('\\', "/");
            if rel.ends_with(".sqlite") && !rel.contains('/') {
                continue; // nahrazeno konzistentní kopií
            }
            if rel.contains("kc/cmd.queue") || rel.contains("stop.flag") {
                continue;
            }
            zw.start_file(rel, opts)?;
            if let Ok(mut f) = std::fs::File::open(ent.path()) {
                let _ = std::io::copy(&mut f, &mut zw);
            }
        }
        for e in std::fs::read_dir(&tmp)? {
            let p = e?.path();
            zw.start_file(p.file_name().unwrap().to_string_lossy().to_string(), opts)?;
            let mut f = std::fs::File::open(&p)?;
            std::io::copy(&mut f, &mut zw)?;
        }
        zw.finish()?;
        let _ = std::fs::remove_dir_all(&tmp);
        // retence
        let keep = self.settings.read().unwrap().backup_keep.max(1) as usize;
        let mut list = self.list_backups();
        list.sort();
        while list.len() > keep {
            let old = list.remove(0);
            let _ = std::fs::remove_file(self.data.join("backups").join(old));
        }
        *self.last_backup.lock().unwrap() = Some(chrono::Local::now().format("%Y-%m-%d %H:%M:%S").to_string());
        self.event(format!("Záloha vytvořena: {name}"));
        Ok(name)
    }

    pub fn list_backups(&self) -> Vec<String> {
        let mut v: Vec<String> = std::fs::read_dir(self.data.join("backups"))
            .map(|d| d.filter_map(|e| e.ok()).map(|e| e.file_name().to_string_lossy().to_string()).filter(|n| n.ends_with(".zip")).collect())
            .unwrap_or_default();
        v.sort();
        v
    }

    pub async fn restore(self: &Arc<Self>, name: &str) -> anyhow::Result<()> {
        anyhow::ensure!(!name.contains('/') && !name.contains('\\') && name.ends_with(".zip"), "Neplatný název zálohy");
        let zip_path = self.data.join("backups").join(name);
        anyhow::ensure!(zip_path.exists(), "Záloha neexistuje");
        let was_running = self.is_running().await;
        self.stop_all().await;
        // pojistka: současný stav uložíme vedle
        let old = self.data.join(format!("world-before-restore-{}", chrono::Local::now().format("%Y%m%d-%H%M%S")));
        let _ = std::fs::rename(self.world_dir(), &old);
        std::fs::create_dir_all(self.world_dir())?;
        let mut z = zip::ZipArchive::new(std::fs::File::open(&zip_path)?)?;
        for i in 0..z.len() {
            let mut f = z.by_index(i)?;
            let Some(rel) = f.enclosed_name() else { continue };
            let dst = self.world_dir().join(rel);
            if f.is_dir() {
                std::fs::create_dir_all(&dst)?;
            } else {
                if let Some(p) = dst.parent() {
                    std::fs::create_dir_all(p)?;
                }
                let mut out = std::fs::File::create(&dst)?;
                std::io::copy(&mut f, &mut out)?;
            }
        }
        self.event(format!("Obnoveno ze zálohy {name}"));
        if was_running {
            self.start_all().await?;
        }
        Ok(())
    }

    // ------------------------------------------------------------------ export / import světa
    pub fn export_world_path(&self) -> anyhow::Result<PathBuf> {
        let name = self.backup_now()?;
        Ok(self.data.join("backups").join(name))
    }

    // ------------------------------------------------------------------ dohled a metriky
    pub async fn supervise(self: Arc<Self>) {
        let mut sys = sysinfo::System::new_all();
        let mut nets = sysinfo::Networks::new_with_refreshed_list();
        let mut tick: u64 = 0;
        let mut last_backup = Instant::now();
        let mut last_ips = String::new();
        let mut recent: Vec<Instant> = Vec::new();
        loop {
            tokio::time::sleep(Duration::from_secs(2)).await;
            tick += 1;
            // restart po pádu
            if *self.desired_running.lock().unwrap() {
                if !self.is_running().await {
                    // ochrana proti smyčce restartů: po 5 pádech za 2 minuty se server zastaví
                    let now = Instant::now();
                    recent.retain(|t: &Instant| now.duration_since(*t) < Duration::from_secs(120));
                    recent.push(now);
                    if recent.len() > 5 {
                        *self.desired_running.lock().unwrap() = false;
                        self.event("Server opakovaně padá – restarty zastaveny. Zkontroluj log serveru.");
                        recent.clear();
                        continue;
                    }
                    *self.crashes.lock().unwrap() += 1;
                    self.event("Server neběží, restartuji");
                    let _ = std::fs::OpenOptions::new().create(true).append(true).open(self.data.join("logs/crashes.log")).and_then(|mut f| {
                        use std::io::Write;
                        writeln!(f, "{} pád/ukončení serveru", chrono::Local::now())
                    });
                    let _ = self.start_luanti().await;
                }
                let proxy_dead = match self.proxy.lock().await.as_mut() {
                    Some(c) => !matches!(c.try_wait(), Ok(None)),
                    None => true,
                };
                if proxy_dead {
                    let _ = self.start_proxy().await;
                }
            }
            // změna IP adresy
            if tick % 5 == 0 {
                let ips = Self::detect_ips();
                let key = ips.iter().map(|i| i.ip.clone()).collect::<Vec<_>>().join(",");
                if key != last_ips {
                    *self.ips.write().unwrap() = ips;
                    if !last_ips.is_empty() {
                        self.event(format!("Změna síťových adres: {key}"));
                    }
                    last_ips = key;
                    if let Ok(true) = self.ensure_certs() {
                        if let Some(t) = self.tls.lock().await.as_ref() {
                            let d = self.data.join("certs");
                            let _ = t.reload_from_pem_file(d.join("server.crt"), d.join("server.key")).await;
                        }
                        if *self.desired_running.lock().unwrap() {
                            if let Some(c) = self.proxy.lock().await.as_mut() {
                                let _ = c.kill().await; // dohled ho nastartuje s novým certifikátem
                            }
                        }
                    }
                }
            }
            // automatické zálohy
            let mins = self.settings.read().unwrap().backup_minutes;
            if mins > 0 && last_backup.elapsed() > Duration::from_secs(mins as u64 * 60) && self.is_running().await {
                last_backup = Instant::now();
                let me = self.clone();
                let _ = tokio::task::spawn_blocking(move || me.backup_now()).await;
            }
            // metriky
            sys.refresh_cpu_all();
            sys.refresh_memory();
            nets.refresh();
            let (rx, tx) = nets.iter().fold((0u64, 0u64), |a, (_, n)| (a.0 + n.received(), a.1 + n.transmitted()));
            let pid = self.luanti_pid().await;
            let (mut scpu, mut smem) = (0.0f32, 0u64);
            if let Some(pid) = pid {
                let p = sysinfo::Pid::from_u32(pid);
                sys.refresh_processes(sysinfo::ProcessesToUpdate::Some(&[p]), true);
                if let Some(pr) = sys.process(p) {
                    scpu = pr.cpu_usage() / sys.cpus().len().max(1) as f32;
                    smem = pr.memory();
                }
            }
            let stats = self.read_stats();
            let disks = sysinfo::Disks::new_with_refreshed_list();
            let free = disks.iter().filter(|d| self.data.starts_with(d.mount_point())).map(|d| d.available_space()).max().unwrap_or(0);
            let s = Sample {
                t: chrono::Local::now().timestamp(),
                cpu: sys.global_cpu_usage(),
                mem_used: sys.used_memory(),
                mem_total: sys.total_memory(),
                net_rx: rx / 2,
                net_tx: tx / 2,
                srv_cpu: scpu,
                srv_mem: smem,
                players: stats["online"].as_u64().unwrap_or(0) as u32,
                lag_ms: (stats["max_lag"].as_f64().unwrap_or(0.0) * 1000.0) as f32,
                disk_free: free,
            };
            let mut m = self.metrics.lock().unwrap();
            m.push_back(s);
            while m.len() > 900 {
                m.pop_front();
            }
        }
    }
}

pub fn copy_dir(src: &Path, dst: &Path) -> std::io::Result<()> {
    std::fs::create_dir_all(dst)?;
    for e in std::fs::read_dir(src)? {
        let e = e?;
        let t = e.file_type()?;
        let to = dst.join(e.file_name());
        if t.is_dir() {
            copy_dir(&e.path(), &to)?;
        } else {
            std::fs::copy(e.path(), to)?;
        }
    }
    Ok(())
}

#[cfg(windows)]
use std::os::windows::process::CommandExt as _;
