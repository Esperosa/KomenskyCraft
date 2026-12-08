//! Jediný EXE: za spustitelným souborem je připojen ZIP s běhovým prostředím (Luanti, proxy, klient, mody).
//! Při prvním spuštění se rozbalí do %LOCALAPPDATA%\KomenskyCraft\runtime (nebo vedle EXE, pokud tam už složka runtime je).
//! Rozložení konce souboru: [ZIP][u64 LE délka ZIPu][8 B magic].
use std::fs::File;
use std::io::{Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};

const MAGIC: &[u8; 8] = b"KCPAYLD1";

pub struct Payload {
    pub exe: PathBuf,
    pub start: u64,
    pub len: u64,
}

pub fn payload() -> Option<Payload> {
    let exe = std::env::current_exe().ok()?;
    let mut f = File::open(&exe).ok()?;
    let total = f.metadata().ok()?.len();
    if total < 16 {
        return None;
    }
    f.seek(SeekFrom::Start(total - 16)).ok()?;
    let mut t = [0u8; 16];
    f.read_exact(&mut t).ok()?;
    if &t[8..16] != MAGIC {
        return None;
    }
    let len = u64::from_le_bytes(t[0..8].try_into().ok()?);
    if len == 0 || len + 16 > total {
        return None;
    }
    Some(Payload { exe, start: total - 16 - len, len })
}

struct Section {
    f: File,
    start: u64,
    len: u64,
    pos: u64,
}

impl Read for Section {
    fn read(&mut self, buf: &mut [u8]) -> std::io::Result<usize> {
        let left = self.len.saturating_sub(self.pos) as usize;
        let n = buf.len().min(left);
        if n == 0 {
            return Ok(0);
        }
        self.f.seek(SeekFrom::Start(self.start + self.pos))?;
        let r = self.f.read(&mut buf[..n])?;
        self.pos += r as u64;
        Ok(r)
    }
}

impl Seek for Section {
    fn seek(&mut self, p: SeekFrom) -> std::io::Result<u64> {
        let np = match p {
            SeekFrom::Start(x) => x as i64,
            SeekFrom::End(x) => self.len as i64 + x,
            SeekFrom::Current(x) => self.pos as i64 + x,
        };
        if np < 0 {
            return Err(std::io::Error::new(std::io::ErrorKind::InvalidInput, "seek"));
        }
        self.pos = np as u64;
        Ok(self.pos)
    }
}

fn stamp_of(p: &Payload) -> String {
    format!("{}-{}", env!("CARGO_PKG_VERSION"), p.len)
}

/// Je potřeba rozbalit? (chybí runtime nebo je z jiné verze)
pub fn needs_extract(home: &Path) -> bool {
    let Some(p) = payload() else { return false };
    let ok = home.join("runtime/luanti/bin/luanti.exe").exists();
    let st = std::fs::read_to_string(home.join("runtime/.payload")).unwrap_or_default();
    !(ok && st.trim() == stamp_of(&p))
}

pub fn has_payload() -> bool {
    payload().is_some()
}

/// Rozbalí běhové prostředí do `home`. Data (`home/data`) se nikdy nemažou.
pub fn extract(home: &Path) -> anyhow::Result<()> {
    let p = payload().ok_or_else(|| anyhow::anyhow!("EXE neobsahuje běhové prostředí"))?;
    let tmp = home.join("runtime.new");
    let _ = std::fs::remove_dir_all(&tmp);
    std::fs::create_dir_all(&tmp)?;
    let n = std::thread::available_parallelism().map(|x| x.get()).unwrap_or(4).clamp(2, 8);
    let errors = std::sync::Mutex::new(Vec::<String>::new());
    std::thread::scope(|sc| {
        for k in 0..n {
            let (p, tmp, errors) = (&p, &tmp, &errors);
            sc.spawn(move || {
                let r: anyhow::Result<()> = (|| {
                    let f = File::open(&p.exe)?;
                    let sec = Section { f, start: p.start, len: p.len, pos: 0 };
                    let mut zip = zip::ZipArchive::new(sec)?;
                    let mut i = k;
                    while i < zip.len() {
                        let mut e = zip.by_index(i)?;
                        i += n;
                        let Some(name) = e.enclosed_name() else { continue };
                        if e.is_dir() {
                            continue;
                        }
                        // runtime/... -> runtime.new/..., ostatní (licenses/...) -> home/...
                        let out = match name.strip_prefix("runtime") {
                            Ok(rel) => tmp.join(rel),
                            Err(_) => tmp.parent().unwrap().join(&name),
                        };
                        if let Some(par) = out.parent() {
                            std::fs::create_dir_all(par)?;
                        }
                        std::io::copy(&mut e, &mut File::create(&out)?)?;
                    }
                    Ok(())
                })();
                if let Err(e) = r {
                    errors.lock().unwrap().push(e.to_string());
                }
            });
        }
    });
    if let Some(e) = errors.lock().unwrap().first() {
        anyhow::bail!("Rozbalení selhalo: {e}");
    }
    std::fs::write(tmp.join(".payload"), stamp_of(&p))?;
    let dst = home.join("runtime");
    let _ = std::fs::remove_dir_all(&dst);
    std::fs::rename(&tmp, &dst)?;
    Ok(())
}
