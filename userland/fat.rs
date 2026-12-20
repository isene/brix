// fat: read the files of a FAT disk (a USB stick, a camera card), without writing to it.
//
//   fat ls /DCIM             the names in a folder (ls alone: the top folder)
//   fat cat /notes.txt       a file, to the screen or a pipe
//   fat get /DCIM here       copy a file or a whole folder to here
//
// The disk is /dev/stick (the usb brick), or the file named after -d. The first
// partition that holds FAT is read, or the whole disk if it has no partitions; -p N
// picks partition N. FAT12, FAT16 and FAT32 with long names are read; exFAT is not.
// Build: rustc --edition 2021 -C opt-level=s -C panic=abort --target x86_64-unknown-linux-musl
use std::fs::File;
use std::io::{self, Read, Seek, SeekFrom, Write};

struct Disk {
    f: File,
    start: u64,   // where the partition starts, in bytes
    bps: u64,     // bytes per sector
    cbytes: u64,  // bytes per cluster
    fat: u64,     // where the first FAT starts, in bytes from start
    data: u64,    // where cluster 2 starts
    root: u64,    // FAT32: the top folder's first cluster. Else: where it starts, in bytes
    rootn: u64,   // FAT12 and 16: the top folder's entries
    bits: u32,    // 12, 16 or 32
    clusters: u64,
}

struct Entry {
    name: String,
    dir: bool,
    first: u64,
    size: u64,
}

fn die(s: &str) -> ! {
    eprintln!("fat: {s}");
    std::process::exit(1)
}

fn le(b: &[u8], at: usize, n: usize) -> u64 {
    (0..n).fold(0, |v, i| v | (b[at + i] as u64) << (8 * i))
}

fn raw(f: &mut File, at: u64, n: usize) -> Vec<u8> {
    let mut buf = vec![0u8; n];
    let mut got = 0;
    while got < n {
        if f.seek(SeekFrom::Start(at + got as u64)).is_err() {
            die("the disk cannot be read there");
        }
        match f.read(&mut buf[got..]) {
            Ok(0) => die("the disk ended early"),
            Ok(k) => got += k,
            Err(e) if e.kind() == io::ErrorKind::WouldBlock => std::thread::yield_now(),
            Err(e) if e.kind() == io::ErrorKind::Interrupted => {}
            Err(_) => die("the disk gave a read error (is a stick plugged in?)"),
        }
    }
    buf
}

// is_fat: does a FAT file system start at byte `at`?
fn is_fat(f: &mut File, at: u64) -> bool {
    let b = raw(f, at, 512);
    let bps = le(&b, 11, 2);
    b[510] == 0x55
        && b[511] == 0xAA
        && (b[0] == 0xEB || b[0] == 0xE9)
        && [512, 1024, 2048, 4096].contains(&bps)
        && b[13] != 0
        && b[16] != 0
        && &b[3..8] != b"EXFAT"
        && &b[3..7] != b"NTFS"
}

// starts: where each partition starts, in bytes: from the GPT if there is one, else
// from the four entries of the first sector.
fn starts(f: &mut File) -> Vec<u64> {
    let b = raw(f, 0, 1024);
    let mut out = Vec::new();
    if &b[512..520] == b"EFI PART" {
        let (at, n, size) = (le(&b, 512 + 72, 8), le(&b, 512 + 80, 4), le(&b, 512 + 84, 4));
        if size < 128 || n > 128 {
            die("the disk's list of partitions makes no sense");
        }
        let t = raw(f, at * 512, (n * size) as usize);
        for k in 0..n as usize {
            let e = &t[k * size as usize..];
            if e[..16].iter().any(|&x| x != 0) {
                out.push(le(e, 32, 8) * 512);
            }
        }
    } else if b[510] == 0x55 && b[511] == 0xAA {
        for k in 0..4 {
            let e = &b[446 + 16 * k..];
            if e[4] != 0 && le(e, 12, 4) != 0 {
                out.push(le(e, 8, 4) * 512);
            }
        }
    }
    out
}

fn open(path: &str, part: usize) -> Disk {
    let mut f = File::open(path).unwrap_or_else(|_| die(&format!("cannot open {path}")));
    let list = starts(&mut f);
    let start = if part > 0 {
        *list.get(part - 1).unwrap_or_else(|| die("the disk has no such partition"))
    } else if is_fat(&mut f, 0) {
        0
    } else {
        match list.iter().find(|&&s| is_fat(&mut f, s)) {
            Some(&s) => s,
            None => die("no FAT file system on the disk (exFAT and NTFS are not read)"),
        }
    };
    if !is_fat(&mut f, start) {
        die("that partition holds no FAT file system");
    }
    let b = raw(&mut f, start, 512);
    let bps = le(&b, 11, 2);
    let cbytes = b[13] as u64 * bps;
    let reserved = le(&b, 14, 2);
    let nfats = b[16] as u64;
    let rootn = le(&b, 17, 2);
    let mut fatsz = le(&b, 22, 2);
    if fatsz == 0 {
        fatsz = le(&b, 36, 4);
    }
    let mut total = le(&b, 19, 2);
    if total == 0 {
        total = le(&b, 32, 4);
    }
    let rootbytes = (rootn * 32 + bps - 1) / bps * bps;
    let rootat = (reserved + nfats * fatsz) * bps;
    let data = rootat + rootbytes;
    if total * bps <= data {
        die("the FAT file system's numbers make no sense");
    }
    let clusters = (total * bps - data) / cbytes;
    // by the rules the number of clusters says which FAT it is; a disk with no top
    // folder of its own and no 16-bit FAT size is FAT32 however small it is
    let bits = if rootn == 0 && le(&b, 22, 2) == 0 {
        32
    } else if clusters < 4085 {
        12
    } else if clusters < 65525 {
        16
    } else {
        32
    };
    let root = if bits == 32 { le(&b, 44, 4) } else { rootat };
    Disk { f, start, bps, cbytes, fat: reserved * bps, data, root, rootn, bits, clusters }
}

impl Disk {
    // next: the cluster after cluster c in its chain, or None at the chain's end.
    fn next(&mut self, c: u64) -> Option<u64> {
        let v = match self.bits {
            12 => {
                let b = raw(&mut self.f, self.start + self.fat + c * 3 / 2, 2);
                let w = le(&b, 0, 2);
                if c & 1 == 1 { w >> 4 } else { w & 0xFFF }
            }
            16 => le(&raw(&mut self.f, self.start + self.fat + c * 2, 2), 0, 2),
            _ => le(&raw(&mut self.f, self.start + self.fat + c * 4, 4), 0, 4) & 0x0FFF_FFFF,
        };
        let end = match self.bits {
            12 => 0xFF8,
            16 => 0xFFF8,
            _ => 0x0FFF_FFF8,
        };
        if v < 2 || v >= end || v >= self.clusters + 2 { None } else { Some(v) }
    }

    // chain: the clusters of a file or folder, from its first one.
    fn chain(&mut self, first: u64) -> Vec<u64> {
        let mut out = Vec::new();
        let mut c = first;
        while c >= 2 && c < self.clusters + 2 {
            out.push(c);
            if out.len() as u64 > self.clusters {
                die("a file's chain of clusters goes in a circle");
            }
            match self.next(c) {
                Some(n) => c = n,
                None => break,
            }
        }
        out
    }

    fn cluster(&mut self, c: u64) -> Vec<u8> {
        raw(&mut self.f, self.start + self.data + (c - 2) * self.cbytes, self.cbytes as usize)
    }

    // folder: the bytes of a folder. first = 0 is the top folder.
    fn folder(&mut self, first: u64) -> Vec<u8> {
        if first == 0 && self.bits != 32 {
            let n = (self.rootn * 32) as usize;
            return raw(&mut self.f, self.start + self.root, n.max(self.bps as usize));
        }
        let first = if first == 0 { self.root } else { first };
        let mut out = Vec::new();
        for c in self.chain(first) {
            out.extend(self.cluster(c));
            if out.len() > 64 << 20 {
                die("a folder is larger than 64 MiB");
            }
        }
        out
    }

    fn list(&mut self, first: u64) -> Vec<Entry> {
        let b = self.folder(first);
        let mut out = Vec::new();
        let mut long: Vec<u16> = Vec::new();
        for e in b.chunks_exact(32) {
            if e[0] == 0 {
                break;
            }
            if e[0] == 0xE5 {
                long.clear();
                continue;
            }
            if e[11] == 0x0F {
                // a piece of a long name: they come last piece first
                let mut piece = Vec::new();
                for at in [1, 3, 5, 7, 9, 14, 16, 18, 20, 22, 24, 28, 30] {
                    piece.push(le(e, at, 2) as u16);
                }
                if e[0] & 0x40 != 0 {
                    long.clear();
                }
                piece.extend(long.drain(..));
                long = piece;
                continue;
            }
            if e[11] & 0x08 != 0 {
                long.clear(); // the disk's label
                continue;
            }
            let name = if long.is_empty() {
                short(e)
            } else {
                let end = long.iter().position(|&c| c == 0).unwrap_or(long.len());
                String::from_utf16_lossy(&long[..end])
            };
            long.clear();
            if name == "." || name == ".." || name.contains('/') || name.is_empty() {
                continue;
            }
            let hi = if self.bits == 32 { le(e, 20, 2) << 16 } else { 0 };
            out.push(Entry {
                name,
                dir: e[11] & 0x10 != 0,
                first: hi | le(e, 26, 2),
                size: le(e, 28, 4),
            });
        }
        out
    }

    // find: the entry at a path. None for the top folder.
    fn find(&mut self, path: &str) -> Option<Entry> {
        let mut at: Option<Entry> = None;
        for part in path.split('/').filter(|p| !p.is_empty()) {
            let first = match &at {
                None => 0,
                Some(e) if e.dir => e.first,
                Some(_) => die(&format!("{path}: not a folder on the way")),
            };
            let want = part.to_lowercase();
            at = Some(
                self.list(first)
                    .into_iter()
                    .find(|e| e.name.to_lowercase() == want)
                    .unwrap_or_else(|| die(&format!("{path}: no such file or folder"))),
            );
        }
        at
    }

    fn copy(&mut self, e: &Entry, out: &mut dyn Write) {
        let mut left = e.size;
        for c in self.chain(e.first) {
            if left == 0 {
                break;
            }
            let b = self.cluster(c);
            let n = left.min(b.len() as u64) as usize;
            if out.write_all(&b[..n]).is_err() {
                std::process::exit(1); // the reader went away
            }
            left -= n as u64;
        }
        if left != 0 {
            die(&format!("{}: the file is cut short on the disk", e.name));
        }
    }

    fn get(&mut self, e: &Entry, to: &str) {
        if e.dir {
            if std::fs::create_dir_all(to).is_err() {
                die(&format!("cannot make the folder {to}"));
            }
            for k in self.list(e.first) {
                self.get(&k, &format!("{to}/{}", k.name));
            }
        } else {
            let mut f = File::create(to).unwrap_or_else(|_| die(&format!("cannot write {to}")));
            self.copy(e, &mut f);
        }
    }
}

// short: an 8.3 name as it is shown: lower case, a dot before the ending.
fn short(e: &[u8]) -> String {
    let text = |b: &[u8]| -> String {
        b.iter().map(|&c| if c < 0x80 { c as char } else { '_' }).collect::<String>().trim_end().to_lowercase()
    };
    let (base, ext) = (text(&e[0..8]), text(&e[8..11]));
    if ext.is_empty() { base } else { format!("{base}.{ext}") }
}

fn main() {
    let mut args: Vec<String> = std::env::args().skip(1).collect();
    let mut disk = String::from("/dev/stick");
    let mut part = 0;
    while args.len() >= 2 && (args[0] == "-d" || args[0] == "-p") {
        if args[0] == "-d" {
            disk = args[1].clone();
        } else {
            part = args[1].parse().unwrap_or_else(|_| die("-p wants a number"));
        }
        args.drain(..2);
    }
    let what = args.first().map(String::as_str).unwrap_or("");
    let path = args.get(1).map(String::as_str).unwrap_or("/");
    match what {
        "ls" => {
            let mut d = open(&disk, part);
            let first = match d.find(path) {
                None => 0,
                Some(e) if e.dir => e.first,
                Some(e) => {
                    println!("{:>10}  {}", e.size, e.name);
                    return;
                }
            };
            let mut all = d.list(first);
            all.sort_by(|a, b| a.name.to_lowercase().cmp(&b.name.to_lowercase()));
            for e in all {
                if e.dir {
                    println!("{:>10}  {}/", "", e.name);
                } else {
                    println!("{:>10}  {}", e.size, e.name);
                }
            }
        }
        "cat" if args.len() == 2 => {
            let mut d = open(&disk, part);
            match d.find(path) {
                Some(e) if !e.dir => d.copy(&e, &mut io::stdout().lock()),
                _ => die(&format!("{path}: a folder (ls lists it)")),
            }
        }
        "get" if args.len() >= 2 => {
            let mut d = open(&disk, part);
            let e = d.find(path).unwrap_or(Entry { name: "stick".into(), dir: true, first: 0, size: 0 });
            let to = args.get(2).cloned().unwrap_or_else(|| e.name.clone());
            let to = if std::path::Path::new(&to).is_dir() { format!("{to}/{}", e.name) } else { to };
            d.get(&e, &to);
        }
        _ => {
            eprintln!("fat ls [FOLDER] | fat cat FILE | fat get FILE-OR-FOLDER [TO]   (-d DISK, -p PARTITION)");
            std::process::exit(2);
        }
    }
}
