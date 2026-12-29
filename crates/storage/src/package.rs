//! Shared ZIP boundary for host packages. Never expose filesystem access to Velaria.dispatch.
use super::*;
use sha2::{Digest, Sha256};
use std::{
    collections::BTreeSet,
    fs::{self, File},
    io::{Read, Seek, SeekFrom, Write},
    path::Path,
};
use zip::{CompressionMethod, ZipArchive, ZipWriter, write::SimpleFileOptions};

const TOTAL: usize = 300 << 20;
pub const COUNT: usize = 4096;
pub(crate) const JSON: usize = 16 << 20;
pub(crate) const UI: usize = 4 << 20;
pub(crate) const ASSET: usize = 64 << 20;

impl From<zip::result::ZipError> for Failure {
    fn from(e: zip::result::ZipError) -> Self {
        Self(Error::invalid("ZIP 文件无效。").detail(e.to_string()))
    }
}
pub(crate) fn path_key(path: &str) -> String {
    path.to_ascii_lowercase()
}

fn limit(name: &str) -> Result<usize> {
    if name.contains(['\\', ':'])
        || name.chars().any(char::is_control)
        || name.split('/').any(|s| matches!(s, "" | "." | ".."))
    {
        return Err(invalid("包内路径无效。"));
    }
    match name {
        "ui.html" => Ok(UI),
        "manifest.json" | "scenario.json" => Ok(JSON),
        _ if name.starts_with("data/") && name.ends_with(".json") => Ok(JSON),
        _ if name.starts_with("hooks/") && name.ends_with(".js") => Ok(HOOK_LIMIT),
        _ if name.starts_with("assets/") => Ok(if name.ends_with(".json") { JSON } else { ASSET }),
        _ => Err(invalid("存在未知包文件。")),
    }
}
fn check_len(name: &str, n: usize, budget: usize) -> Result<()> {
    if n == 0 || n > limit(name)?.min(budget) {
        return Err(invalid("包文件为空、单项超限或累计超过 300 MiB。"));
    }
    Ok(())
}
const TYPES: &[(&str, &str)] = &[
    ("image/png", "png"),
    ("image/jpeg", "jpg"),
    ("image/webp", "webp"),
    ("image/gif", "gif"),
    ("image/avif", "avif"),
    ("image/bmp", "bmp"),
    ("image/svg+xml", "svg"),
    ("audio/mpeg", "mp3"),
    ("audio/ogg", "ogg"),
    ("audio/wav", "wav"),
    ("audio/webm", "webm"),
    ("audio/mp4", "m4a"),
    ("audio/aac", "aac"),
    ("audio/flac", "flac"),
    ("application/json", "json"),
];
pub fn extension(mime: &str) -> Result<&'static str> {
    TYPES
        .iter()
        .find(|(m, _)| *m == mime)
        .map(|(_, e)| *e)
        .ok_or_else(|| invalid("不支持的资产类型。"))
}
pub fn mime(path: &str) -> Result<&'static str> {
    let ext = path.rsplit('.').next().unwrap_or_default();
    TYPES
        .iter()
        .find(|(_, e)| {
            e.eq_ignore_ascii_case(ext)
                || (*e == "jpg" && ext == "jpeg")
                || (*e == "m4a" && ext == "mp4")
        })
        .map(|(m, _)| *m)
        .ok_or_else(|| invalid("不支持的资产格式。"))
}
/// Remote responses never inherit the broader local package format list.
pub fn remote_media_mime(ext: &str) -> Result<&'static str> {
    match ext {
        "webp" | "png" | "jpg" | "jpeg" | "gif" | "avif" | "m4a" | "mp3" | "ogg" | "wav"
        | "flac" | "json" => mime(ext),
        _ => Err(invalid("不支持的远程媒体格式。")),
    }
}
pub fn digest(bytes: &[u8]) -> String {
    format!("{:x}", Sha256::digest(bytes))
}
#[derive(Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Asset {
    pub id: String,
    pub path: String,
    pub mime_type: String,
    pub byte_size: usize,
}
pub(crate) fn check_text(mime: &str, data: &[u8]) -> Result<()> {
    match mime {
        "application/json" => {
            serde_json::from_slice::<Value>(data)?;
        }
        "text/javascript" => {
            let source = std::str::from_utf8(data).map_err(|_| invalid("脚本必须为 UTF-8。"))?;
            if source.trim().is_empty() {
                return Err(invalid("脚本不能为空。"));
            }
            script::check(source).map_err(invalid)?;
        }
        "text/html" | "image/svg+xml" => {
            std::str::from_utf8(data).map_err(|_| invalid("文本资产必须为 UTF-8。"))?;
        }
        _ => {}
    }
    Ok(())
}

impl Asset {
    pub fn new(id: String, mime_type: String, byte_size: usize) -> Result<Self> {
        let path = if mime_type == "text/html" {
            "ui.html".into()
        } else {
            format!("assets/{id}.{}", extension(&mime_type)?)
        };
        check_len(&path, byte_size, TOTAL)?;
        Ok(Self {
            id,
            path,
            mime_type,
            byte_size,
        })
    }
    pub fn from_db(c: &Connection, id: &str) -> Result<Self> {
        let info = assets::info(c, id)?;
        Self::new(info.id, info.mime_type, info.byte_length as usize)
    }
    /// Verify the bytes once. Imports persist the verified digest in the caller's transaction.
    pub fn accept(&self, data: &[u8], db: Option<&Connection>) -> Result<()> {
        self.verify(data)?;
        if let Some(c) = db
            && assets::put_hashed(c, &self.id, &self.mime_type, data, false)?.mime_type
                != self.mime_type
        {
            return Err(invalid("资产类型冲突。"));
        }
        Ok(())
    }
    pub fn verify(&self, data: &[u8]) -> Result<()> {
        if data.len() != self.byte_size || digest(data) != self.id {
            return Err(invalid("资产长度或 SHA-256 校验失败。"));
        }
        check_text(&self.mime_type, data)
    }
}
pub fn validate_assets(items: &[Asset], scenario: bool) -> Result<usize> {
    let mut ids = BTreeSet::new();
    let mut size = 0;
    let mut paths = BTreeSet::new();
    for a in items {
        if !ids.insert(&a.id)
            || a.id.len() != 64
            || !a
                .id
                .bytes()
                .all(|b| b.is_ascii_hexdigit() && !b.is_ascii_uppercase())
            || (!scenario && a.mime_type == "text/html")
            || !paths.insert(path_key(&a.path))
            || match (scenario, a.mime_type.as_str()) {
                (true, "application/json") => {
                    !a.path.starts_with("data/") || !a.path.ends_with(".json")
                }
                (true, "text/javascript") => {
                    !a.path.starts_with("hooks/") || !a.path.ends_with(".js")
                }
                _ => *a != Asset::new(a.id.clone(), a.mime_type.clone(), a.byte_size)?,
            }
        {
            return Err(invalid("资产清单无效。"));
        }
        check_len(&a.path, a.byte_size, TOTAL - size)?;
        size += a.byte_size;
    }
    Ok(size)
}

pub struct Reader<R> {
    zip: ZipArchive<R>,
    left: BTreeSet<String>,
    unpack_to: Option<std::path::PathBuf>,
    budget: usize,
}
impl Reader<File> {
    pub fn open(path: &str) -> Result<Self> {
        Self::new(File::open(path)?)
    }
}
impl<R: Read + Seek> Reader<R> {
    pub fn new(mut input: R) -> Result<Self> {
        if input.seek(SeekFrom::End(0))? > TOTAL as u64 {
            return Err(invalid("ZIP 包超过 300 MiB。"));
        }
        if zip::unstable::read::ZipIterable::try_new(&mut input, Default::default())?.len() > COUNT
        {
            return Err(invalid("包内条目超过 4096 项。"));
        }
        let mut zip = ZipArchive::new(input)?;
        if zip.len() > COUNT || zip.has_duplicate_names() {
            return Err(invalid("包内条目重复或超过 4096 项。"));
        }
        let mut left = BTreeSet::new();
        let mut budget = TOTAL;
        for i in 0..zip.len() {
            let f = zip.by_index_data(i)?;
            let name = f.name()?;
            if !f.is_file()
                || f.is_symlink()
                || name.as_bytes() != f.name_raw()
                || !left.insert(name.to_string())
            {
                return Err(invalid("仅允许普通文件和唯一的 UTF-8 路径。"));
            }
            let n = usize::try_from(f.size()).map_err(|_| invalid("文件过大。"))?;
            check_len(&name, n, budget)?;
            budget -= n;
        }
        zip.validate_header_consistency()?;
        Ok(Self {
            zip,
            left,
            unpack_to: None,
            budget: TOTAL,
        })
    }
    pub fn read(&mut self, name: &str) -> Result<Vec<u8>> {
        if !self.left.remove(name) {
            return Err(invalid("缺少文件或重复引用。"));
        }
        let f = self.zip.by_name(name)?;
        let size = f.size();
        let data = bounded(f, name, &mut self.budget)?;
        if data.len() as u64 != size {
            return Err(invalid("ZIP 文件长度不符。"));
        }
        if let Some(dir) = &self.unpack_to {
            let path = dir.join(name);
            fs::create_dir_all(path.parent().unwrap())?;
            File::create_new(path)?.write_all(&data)?;
        }
        Ok(data)
    }
    pub fn finish(self) -> Result<()> {
        if !self.left.is_empty() {
            return Err(invalid("包中存在未声明的文件。"));
        }
        Ok(())
    }
}
// Never trust the central directory's uncompressed size. Probe one byte beyond the actual budget.
fn bounded(source: impl Read, name: &str, budget: &mut usize) -> Result<Vec<u8>> {
    let mut data = vec![];
    source
        .take(limit(name)?.min(*budget) as u64 + 1)
        .read_to_end(&mut data)?;
    check_len(name, data.len(), *budget)?;
    *budget -= data.len();
    Ok(data)
}
pub struct Project<'a> {
    root: &'a Path,
    budget: usize,
    count: usize,
}
impl<'a> Project<'a> {
    pub fn new(root: &'a Path) -> Self {
        Self {
            root,
            budget: TOTAL,
            count: 0,
        }
    }
    pub fn read(&mut self, name: &str) -> Result<Vec<u8>> {
        limit(name)?;
        self.count += 1;
        if self.count > COUNT {
            return Err(invalid("工程文件超过 4096 项。"));
        }
        let mut path = self.root.to_owned();
        for part in name.split('/') {
            path.push(part);
            if path.symlink_metadata()?.is_symlink() {
                return Err(invalid("工程文件不允许符号链接。"));
            }
        }
        if !path.is_file() {
            return Err(invalid("请使用普通文件。"));
        }
        bounded(File::open(path)?, name, &mut self.budget)
    }
}

pub struct Writer<'a> {
    zip: ZipWriter<&'a mut File>,
    budget: usize,
    count: usize,
}
impl Writer<'_> {
    pub fn add(&mut self, name: &str, data: &[u8]) -> Result<()> {
        check_len(name, data.len(), self.budget)?;
        self.budget -= data.len();
        self.count += 1;
        if self.count > COUNT {
            return Err(invalid("包文件超过 4096 项。"));
        }
        let method = if name.starts_with("assets/") && !name.ends_with(".json") {
            CompressionMethod::Stored
        } else {
            CompressionMethod::Deflated
        };
        self.zip.start_file(
            name,
            SimpleFileOptions::default().compression_method(method),
        )?;
        self.zip.write_all(data)?;
        Ok(())
    }
    pub fn asset(&mut self, a: &Asset, data: &[u8]) -> Result<()> {
        a.verify(data)?;
        self.add(&a.path, data)
    }
}
/// Never replace a live library or one of its SQLite sidecars.
pub fn check_output(c: &Connection, path: &str) -> Result<()> {
    if let Some(db) = c.path().filter(|s| !s.is_empty())
        && Path::new(path).try_exists()?
    {
        let target = Path::new(path).canonicalize()?;
        let db = Path::new(db).canonicalize()?;
        if ["", "-wal", "-shm", "-journal", ".lock"]
            .iter()
            .any(|suffix| {
                let mut name = db.clone().into_os_string();
                name.push(suffix);
                target == Path::new(&name)
            })
        {
            return Err(invalid("导出路径不能覆盖当前数据库。"));
        }
    }
    Ok(())
}
pub fn write(
    path: &str,
    count: usize,
    build: impl FnOnce(&mut Writer) -> Result<()>,
) -> Result<PackageExportResult> {
    let target = Path::new(path);
    let mut tmp =
        tempfile::NamedTempFile::new_in(target.parent().ok_or_else(|| invalid("导出路径无效。"))?)?;
    let byte_size = {
        let mut out = Writer {
            zip: ZipWriter::new(tmp.as_file_mut()),
            budget: TOTAL,
            count: 0,
        };
        build(&mut out)?;
        let file = out.zip.finish()?;
        let byte_size = file.metadata()?.len();
        if byte_size > TOTAL as u64 {
            return Err(invalid("ZIP 包超过 300 MiB。"));
        }
        file.sync_all()?;
        byte_size
    };
    tmp.persist(target).map_err(|e| e.error)?;
    Ok(PackageExportResult {
        path: path.into(),
        byte_size,
        asset_count: count,
    })
}
/// Mirror the validator's reads into a private sibling directory, then publish the complete tree.
pub fn unpack<T>(
    input: &Path,
    dir: &Path,
    validate: impl FnOnce(Reader<File>) -> Result<T>,
) -> Result<()> {
    let mut reader = Reader::new(File::open(input)?)?;
    if dir.try_exists()?
        && (!dir.symlink_metadata()?.is_dir() || fs::read_dir(dir)?.next().is_some())
    {
        return Err(invalid("请选择空目录。"));
    }
    let parent = dir.parent().ok_or_else(|| invalid("解包路径无效。"))?;
    fs::create_dir_all(parent)?;
    let tmp = tempfile::tempdir_in(parent)?;
    reader.unpack_to = Some(tmp.path().to_owned());
    validate(reader)?;
    // Windows cannot rename a directory onto an existing empty directory.
    #[cfg(windows)]
    if dir.try_exists()? {
        fs::remove_dir(dir)?;
    }
    fs::rename(tmp.path(), dir)?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Cursor;

    fn archive(names: &[&str]) -> Vec<u8> {
        let mut writer = ZipWriter::new(Cursor::new(Vec::new()));
        for name in names {
            writer
                .start_file(name, SimpleFileOptions::default())
                .unwrap();
            writer.write_all(b"x").unwrap();
        }
        writer.finish().unwrap().into_inner()
    }
    #[test]
    fn rejects_unsafe_paths_links_duplicates_and_excess_entries() {
        for path in [
            "/ui.html",
            "../ui.html",
            "assets/../a",
            "assets//a",
            "assets/a\\b",
            "assets/a\nb",
            "assets/C:/a",
        ] {
            assert!(limit(path).is_err());
        }
        let mut bytes = archive(&["assets/aaa", "assets/bbb"]);
        for i in 0..bytes.len() - 10 {
            if &bytes[i..i + 10] == b"assets/bbb" {
                bytes[i + 7..i + 10].copy_from_slice(b"aaa");
            }
        }
        assert!(Reader::new(Cursor::new(bytes)).is_err());
        let mut writer = ZipWriter::new(Cursor::new(Vec::new()));
        writer
            .add_symlink("ui.html", "../x", SimpleFileOptions::default())
            .unwrap();
        assert!(Reader::new(writer.finish().unwrap()).is_err());
        let mut writer = ZipWriter::new(Cursor::new(Vec::new()));
        for i in 0..=COUNT {
            writer
                .start_file(
                    format!("assets/{i}"),
                    SimpleFileOptions::default().compression_method(CompressionMethod::Stored),
                )
                .unwrap();
            writer.write_all(b"a").unwrap();
        }
        assert!(Reader::new(writer.finish().unwrap()).is_err());
        let mut traversal = archive(&["assets/aa/ab"]);
        for i in 0..traversal.len() - 12 {
            if &traversal[i..i + 12] == b"assets/aa/ab" {
                traversal[i + 7..i + 9].copy_from_slice(b"..");
            }
        }
        assert!(Reader::new(Cursor::new(traversal)).is_err());
    }
    #[test]
    fn deflate_bomb_with_forged_sizes_is_bounded_by_real_output() {
        let mut writer = ZipWriter::new(Cursor::new(Vec::new()));
        writer
            .start_file(
                "hooks/0_x.js",
                SimpleFileOptions::default().compression_method(CompressionMethod::Deflated),
            )
            .unwrap();
        writer.write_all(&vec![0; HOOK_LIMIT + 1]).unwrap();
        let mut data = writer.finish().unwrap().into_inner();
        assert!(data.len() < 10000);
        let central = data.windows(4).position(|x| x == b"PK\x01\x02").unwrap();
        for start in [22, central + 24] {
            data[start..start + 4].copy_from_slice(&1u32.to_le_bytes());
        }
        assert!(
            Reader::new(Cursor::new(data))
                .and_then(|mut r| r.read("hooks/0_x.js"))
                .is_err()
        );
        let mut budget = 5;
        assert!(bounded(&b"abc"[..], "assets/a", &mut budget).is_ok());
        assert!(bounded(&b"abc"[..], "assets/b", &mut budget).is_err());
    }
    #[test]
    fn limits_compression_and_atomic_replace() {
        for (name, max) in [
            ("assets/abc.png", ASSET),
            ("ui.html", UI),
            ("manifest.json", JSON),
            ("assets/x.json", JSON),
            ("data/x.json", JSON),
            ("hooks/0_x.js", HOOK_LIMIT),
        ] {
            assert!(check_len(name, 0, TOTAL).is_err());
            assert!(check_len(name, max, TOTAL).is_ok());
            assert!(check_len(name, max + 1, TOTAL).is_err());
        }
        let tmp = tempfile::tempdir().unwrap();
        let path = tmp.path().join("file.vela");
        let name = path.to_str().unwrap();
        fs::write(&path, b"original").unwrap();
        assert!(write(name, 0, |w| w.add("ui.html", b"")).is_err());
        assert_eq!(fs::read(&path).unwrap(), b"original");
        write(name, 0, |w| {
            for n in [
                "assets/a.png",
                "assets/a.mp3",
                "assets/a.svg",
                "assets/a.json",
                "ui.html",
                "hooks/0_x.js",
                "manifest.json",
            ] {
                w.add(n, b"data")?;
            }
            Ok(())
        })
        .unwrap();
        let zip = ZipArchive::new(File::open(path).unwrap()).unwrap();
        for i in 0..zip.len() {
            assert_eq!(
                zip.by_index_data(i).unwrap().compression(),
                if i < 3 {
                    CompressionMethod::Stored
                } else {
                    CompressionMethod::Deflated
                }
            );
        }
    }
}
