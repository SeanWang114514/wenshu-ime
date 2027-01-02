import hashlib
import json
import os
from pathlib import Path
import re
import zipfile


root = Path(__file__).resolve().parents[1]
archive_root = root / "output/archive-build-20270102/research-archive"
excluded = {
    "output/archive-build-20270102": "archive build outputs",
    "output/nova-public-20270101/profile-before": "private experiment profile",
    "output/nova-public-20270101/profile-after": "private experiment profile",
    "output/nova-active-memory-20270101/profile": "private experiment profile",
    "output/ui-probe/chrome-fresh/profile": "browser storage",
}
text_extensions = {
    ".md", ".txt", ".json", ".jsonl", ".log", ".py", ".ps1", ".lua",
    ".yaml", ".yml", ".csv", ".tsv", ".patch", ".diff", ".bat", ".cmd",
    ".sh", ".xml", ".html", ".css", ".js", ".in", ".toml", ".cfg",
    ".ini", ".cc", ".cpp", ".h", ".rs", ".tsx", ".conllu", ".out", ".err",
}
secret_patterns = [
    rb"sk-[A-Za-z0-9_-]{16,}",
    rb"gh[pousr]_[A-Za-z0-9]{20,}",
    rb"github_pat_[A-Za-z0-9_]{30,}",
    rb"AKIA[0-9A-Z]{16}",
    rb"AIza[0-9A-Za-z_-]{30,}",
    rb"-----BEGIN (?:[A-Z ]+ )?PRIVATE KEY-----",
    rb"Bearer\s+[A-Za-z0-9._~+/-]{24,}",
]
records = []
omitted = []
payloads = {}
for current, directories, names in os.walk(root, followlinks=False):
    relative_directory = Path(current).relative_to(root).as_posix()
    if relative_directory in excluded:
        omitted.append({"path": relative_directory, "reason": excluded[relative_directory]})
        directories[:] = []
        continue
    directories[:] = sorted(directories)
    for name in sorted(names):
        source = Path(current) / name
        relative = source.relative_to(root).as_posix()
        if source.is_symlink() or source.suffix.lower() not in text_extensions:
            omitted.append({"path": relative, "reason": "unreviewed media or binary artifact"})
            continue
        content = source.read_bytes()
        if any(re.search(pattern, content) for pattern in secret_patterns):
            raise SystemExit(f"Credential pattern detected; not publishing: {relative}")
        replacements = 0
        for original, replacement in [
            (b"C:\\\\Users\\\\SeanWang", b"C:\\\\Users\\\\USER"),
            (b"C:\\Users\\USER", b"C:\\Users\\USER"),
            (b"C:/Users/USER", b"C:/Users/USER"),
        ]:
            replacements += content.count(original)
            content = content.replace(original, replacement)
        payloads[relative] = content
        records.append({
            "path": relative,
            "size": len(content),
            "sha256": hashlib.sha256(content).hexdigest(),
            "sourceSha256": hashlib.sha256(source.read_bytes()).hexdigest(),
            "localUserPathReplacements": replacements,
        })

readme = """# 文枢上游调研文本档案（2027-01-02）

这是调研目录的可公开文本档案，不是整个工作区、用户数据或可安装产品的备份。
包含报告、脚本、历史源码快照、测试数据、原始 JSONL 与构建日志。
实验 profile、浏览器存储、凭据、剪贴板、未审查截图、历史二进制和无关字体不包含在内。
本机用户路径 C:/Users/USER 已在副本中统一替换为 C:/Users/USER；GitHub 用户名未替换。
manifest 的 sha256/size 对应公开副本，sourceSha256 对应本地原件；不改本地证据。
本目录按字节保存，禁止 Git 换行规范化；ARCHIVE_MANIFEST.json 不包含自身。
SHA-256 验证是文件完整性检查，不是输入法准确率、真实性或隐私审计的保证。
历史源码/语料沿用各自上游许可；语料来源和许可见 output/nova-public-20270101/dataset/source/。
产品安装请使用 v1.1.11，而非调研档案 Release；语音与跨机功能验收边界见发布说明。
""".encode("utf-8")
payloads["ARCHIVE_README.md"] = readme
payloads[".gitattributes"] = b"** -text\n"
payloads[".gitignore"] = b"!*\n!*/\n"
for name in ["ARCHIVE_README.md", ".gitattributes", ".gitignore"]:
    content = payloads[name]
    records.append({"path": name, "size": len(content), "sha256": hashlib.sha256(content).hexdigest()})
manifest = {
    "format": 2,
    "date": "2027-01-02",
    "scope": "public text evidence; not a full workspace backup",
    "fileCount": len(records),
    "totalBytes": sum(record["size"] for record in records),
    "files": sorted(records, key=lambda record: record["path"]),
    "excluded": sorted(omitted, key=lambda record: record["path"]),
}
payloads["ARCHIVE_MANIFEST.json"] = (json.dumps(manifest, ensure_ascii=False, indent=2) + "\n").encode("utf-8")
archive_root.mkdir(parents=True, exist_ok=True)
for relative, content in payloads.items():
    destination = archive_root / relative
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.write_bytes(content)
unexpected = [path.relative_to(archive_root).as_posix() for path in archive_root.rglob("*") if path.is_file() and path.relative_to(archive_root).as_posix() not in payloads]
if unexpected:
    raise SystemExit(f"Unexpected existing archive entries: {unexpected}")
zip_path = archive_root.parent / "Wenshu-research-archive-20270102-v2.zip"
with zipfile.ZipFile(zip_path, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
    for relative, content in sorted(payloads.items()):
        entry = zipfile.ZipInfo(relative, (2027, 1, 2, 0, 0, 0))
        entry.compress_type = zipfile.ZIP_DEFLATED
        archive.writestr(entry, content)
with zipfile.ZipFile(zip_path) as archive:
    if archive.testzip() is not None:
        raise SystemExit("ZIP CRC verification failed")
    for record in records:
        content = archive.read(record["path"])
        if len(content) != record["size"] or hashlib.sha256(content).hexdigest() != record["sha256"]:
            raise SystemExit(f"ZIP manifest mismatch: {record['path']}")
print(json.dumps({"entries": len(payloads), "bytes": zip_path.stat().st_size, "sha256": hashlib.sha256(zip_path.read_bytes()).hexdigest(), "excludedEntries": len(omitted)}, ensure_ascii=False))
