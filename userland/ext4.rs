// ext4: read the files of a Linux disk, without mounting it and without writing to it.
//
//   ext4 ls /home            the names in a folder
//   ext4 cat /etc/hostname   a file, to the screen or a pipe
//   ext4 get /home/x here    copy a file or a whole folder to here
//
// The disk is /dev/nvme (the nvme brick), or the file named after -d. The first
// partition that holds ext4 is read; -p N picks partition N. Nothing is ever written
// to the disk, and the journal is not replayed: after an unclean Linux shutdown the
// newest changes may be missing, and ext4 says so.
// Build: rustc --edition 2021 -C opt-level=s -C panic=abort --target x86_64-unknown-linux-musl
use std::fs::File;
use std::io::{self, Read, Seek, SeekFrom, Write};

const STEP: usize = 65536; // the most the nvme brick reads at once

struct Disk {
    f: File,
    start: u64, // where the partition starts, in bytes
    bs: u64,    // block size
    ipg: u64,   // inodes per group
    isize: u64, // bytes per inode
    dsize: u64, // bytes per group description
    first: u64, // the first data block
}

fn die(s: &str) -> ! {
    eprintln!("ext4: {s}");
    std::process::exit(1)
}

fn le(b: &[u8], at: usize, n: usize) -> u64 {
    (0..n).fold(0, |v, i| v | (b[at + i] as u64) << (8 * i))
}

// raw: bytes from the disk. The disk gives whole sectors only, 64 KiB at most.
fn raw(f: &mut File, at: u64, n: usize) -> Vec<u8> {
    let from = at & !511;
    let skip = (at - from) as usize;
    let want = (skip + n + 511) & !511;
    let mut buf = vec![0u8; want];
    let mut got = 0;
    while got < want {
        let step = STEP.min(want - got);
        if f.seek(SeekFrom::Start(from + got as u64)).is_err() {
            die("the disk cannot be read there");
        }
        match f.read(&mut buf[got..got + step]) {
            Ok(0) => die("the disk ended early"),
            Ok(k) => got += k,
            Err(e) if e.kind() == io::ErrorKind::WouldBlock => std::thread::yield_now(),
            Err(e) if e.kind() == io::ErrorKind::Interrupted => {}
            Err(_) => die("the disk gave a read error"),
        }
    }
    buf[skip..skip + n].to_vec()
}

struct Inode {
    mode: u64,
    size: u64,
    flags: u64,
    block: Vec<u8>, // its 60 bytes of block map
}

impl Disk {
    fn read(&mut self, at: u64, n: usize) -> Vec<u8> {
        raw(&mut self.f, self.start + at, n)
    }

    fn inode(&mut self, n: u64) -> Inode {
        let group = (n - 1) / self.ipg;
        let at = (self.first + 1) * self.bs + group * self.dsize;
        let d = self.read(at, self.dsize as usize);
        let mut table = le(&d, 8, 4);
        if self.dsize >= 64 {
            table |= le(&d, 40, 4) << 32;
        }
        let i = self.read(table * self.bs + ((n - 1) % self.ipg) * self.isize, 128);
        Inode {
            mode: le(&i, 0, 2),
            size: le(&i, 4, 4) | le(&i, 108, 4) << 32,
            flags: le(&i, 32, 4),
            block: i[40..100].to_vec(),
        }
    }

    // spans: where the file's blocks are, as (first block of the file, how many, block on
    // the disk). A span that was never written has disk block 0: it reads as zeros.
    fn spans(&mut self, node: &[u8], out: &mut Vec<(u64, u64, u64)>) {
        if le(node, 0, 2) != 0xF30A {
            die("a file's block map is broken");
        }
        let (count, depth) = (le(node, 2, 2) as usize, le(node, 6, 2));
        for k in 0..count {
            let e = &node[12 + k * 12..24 + k * 12];
            if depth == 0 {
                let len = le(e, 4, 2);
                let disk = le(e, 8, 4) | le(e, 6, 2) << 32;
                if len > 32768 {
                    out.push((le(e, 0, 4), len - 32768, 0));
                } else {
                    out.push((le(e, 0, 4), len, disk));
                }
            } else {
                let below = le(e, 4, 4) | le(e, 8, 2) << 32;
                let b = self.read(below * self.bs, self.bs as usize);
                self.spans(&b, out);
            }
        }
    }

    // data: the file's bytes go to `to`, in pieces.
    fn data(&mut self, i: &Inode, to: &mut dyn Write) -> io::Result<()> {
        if i.flags & 0x10000000 != 0 {
            return to.write_all(&i.block[..(i.size as usize).min(60)]); // kept in the inode
        }
        if i.flags & 0x80000 == 0 {
            if i.mode >> 12 == 0xA && i.size < 60 {
                return to.write_all(&i.block[..i.size as usize]); // a short link's text
            }
            die("this file is stored the old ext2 way, which ext4 does not read");
        }
        let mut spans = Vec::new();
        self.spans(&i.block, &mut spans);
        spans.sort();
        let zeros = vec![0u8; STEP];
        let mut done = 0u64;
        for (block, len, disk) in spans {
            let (from, mut left) = (block * self.bs, len * self.bs);
            while done < from.min(i.size) {
                let n = (from.min(i.size) - done).min(STEP as u64) as usize; // a hole
                to.write_all(&zeros[..n])?;
                done += n as u64;
            }
            let mut at = disk * self.bs;
            while left > 0 && done < i.size {
                let n = left.min(i.size - done).min(STEP as u64) as usize;
                if disk == 0 {
                    to.write_all(&zeros[..n])?;
                } else {
                    to.write_all(&self.read(at, n))?;
                }
                at += n as u64;
                left -= n as u64;
                done += n as u64;
            }
        }
        while done < i.size {
            let n = (i.size - done).min(STEP as u64) as usize;
            to.write_all(&zeros[..n])?;
            done += n as u64;
        }
        Ok(())
    }

    fn bytes(&mut self, i: &Inode) -> Vec<u8> {
        let mut v = Vec::new();
        let _ = self.data(i, &mut v);
        v
    }

    // names: what a folder holds, as (name, inode, type: 1 file, 2 folder, 7 link).
    fn names(&mut self, i: &Inode) -> Vec<(String, u64, u8)> {
        let d = self.bytes(i);
        let (mut at, mut out) = (0, Vec::new());
        while at + 8 <= d.len() {
            let (ino, rec, len) = (le(&d, at, 4), le(&d, at + 4, 2) as usize, d[at + 6] as usize);
            if rec < 8 {
                break;
            }
            if ino != 0 && len > 0 && at + 8 + len <= d.len() && d[at + 7] != 0xDE {
                let name = String::from_utf8_lossy(&d[at + 8..at + 8 + len]).into_owned();
                if name != "." && name != ".." {
                    out.push((name, ino, d[at + 7]));
                }
            }
            at += rec;
        }
        out.sort();
        out
    }

    // find: the inode a path names. Links are followed, 20 at most.
    fn find(&mut self, path: &str, links: &mut u32) -> u64 {
        let mut trail: Vec<u64> = vec![2];
        let mut parts: Vec<String> = path.split('/').rev().map(String::from).collect();
        while let Some(part) = parts.pop() {
            if part.is_empty() || part == "." {
                continue;
            }
            if part == ".." {
                if trail.len() > 1 {
                    trail.pop();
                }
                continue;
            }
            let dir = self.inode(*trail.last().unwrap());
            if dir.mode >> 12 != 4 {
                die(&format!("{path}: a part of that path is no folder"));
            }
            let Some((_, ino, _)) = self.names(&dir).into_iter().find(|e| e.0 == part) else {
                die(&format!("{path}: no such file or folder"))
            };
            let i = self.inode(ino);
            if i.mode >> 12 != 0xA {
                trail.push(ino);
                continue;
            }
            *links += 1;
            if *links > 20 {
                die(&format!("{path}: too many links in a row"));
            }
            let target = String::from_utf8_lossy(&self.bytes(&i)).into_owned();
            if target.starts_with('/') {
                trail.truncate(1);
            }
            parts.extend(target.split('/').rev().map(String::from));
        }
        *trail.last().unwrap()
    }

    // get: copy a file or a folder with all in it to `to`. Links are skipped.
    fn get(&mut self, ino: u64, to: &str, count: &mut (u64, u64)) {
        let i = self.inode(ino);
        match i.mode >> 12 {
            4 => {
                let _ = std::fs::create_dir_all(to);
                for (name, child, _) in self.names(&i) {
                    self.get(child, &format!("{to}/{name}"), count);
                }
            }
            8 => {
                let Ok(mut f) = File::create(to) else { die(&format!("{to}: cannot be made")) };
                if self.data(&i, &mut f).is_err() {
                    die(&format!("{to}: cannot be written"));
                }
                count.0 += 1;
                count.1 += i.size;
            }
            _ => {}
        }
    }
}

// open: find the partition and read what ext4 says about itself.
fn open(dev: &str, pick: usize) -> Disk {
    let Ok(mut f) = File::open(dev) else { die(&format!("{dev} cannot be opened")) };
    let mut starts = vec![0u64]; // a file that is the file system itself
    let head = raw(&mut f, 512, 512);
    if &head[..8] == b"EFI PART" {
        let (at, n, size) = (le(&head, 72, 8), le(&head, 80, 4).min(128), le(&head, 84, 4));
        let table = raw(&mut f, at * 512, (n * size) as usize);
        starts = (0..n as usize)
            .map(|k| le(&table, k * size as usize + 32, 8) * 512)
            .collect();
    }
    for (k, &start) in starts.iter().enumerate() {
        if start == 0 && starts.len() > 1 || pick != 0 && pick != k + 1 {
            continue;
        }
        let sb = raw(&mut f, start + 1024, 1024);
        if le(&sb, 56, 2) != 0xEF53 {
            continue;
        }
        let incompat = le(&sb, 96, 4);
        if incompat & 4 != 0 {
            eprintln!("ext4: Linux did not shut down cleanly: its newest changes may be missing");
        }
        if incompat & !0x000266C6 != 0 {
            die("this ext4 has a feature ext4 does not read (ciphered or packed files)");
        }
        return Disk {
            f,
            start,
            bs: 1024 << le(&sb, 24, 4),
            ipg: le(&sb, 40, 4),
            isize: le(&sb, 88, 2),
            dsize: if incompat & 0x80 != 0 { le(&sb, 254, 2).max(32) } else { 32 },
            first: le(&sb, 20, 4),
        };
    }
    die("no ext4 found on the disk")
}

fn main() {
    let mut args: Vec<String> = std::env::args().skip(1).collect();
    let (mut dev, mut pick) = (String::from("/dev/nvme"), 0);
    while args.len() >= 2 && (args[0] == "-d" || args[0] == "-p") {
        if args[0] == "-d" {
            dev = args[1].clone();
        } else {
            pick = args[1].parse().unwrap_or(0);
        }
        args.drain(..2);
    }
    if args.len() < 2 || !["ls", "cat", "get"].contains(&args[0].as_str()) {
        die("usage: ext4 [-d DISK] [-p PARTITION] ls FOLDER | cat FILE | get PATH [TO]");
    }
    let mut disk = open(&dev, pick);
    let ino = disk.find(&args[1], &mut 0);
    let i = disk.inode(ino);
    match args[0].as_str() {
        "ls" if i.mode >> 12 == 4 => {
            let out = io::stdout();
            let mut out = out.lock();
            for (name, _, kind) in disk.names(&i) {
                let mark = if kind == 2 { "/" } else if kind == 7 { "@" } else { "" };
                let _ = writeln!(out, "{name}{mark}");
            }
        }
        "ls" => println!("{}", args[1]),
        "cat" if i.mode >> 12 == 8 => {
            let out = io::stdout();
            if disk.data(&i, &mut out.lock()).is_err() {
                std::process::exit(1);
            }
        }
        "cat" => die(&format!("{}: no plain file", args[1])),
        _ => {
            let name = args[1].trim_end_matches('/').rsplit('/').next().unwrap_or("");
            let to = args.get(2).cloned().unwrap_or_else(|| {
                if name.is_empty() { String::from("root") } else { name.to_string() }
            });
            let mut count = (0, 0);
            disk.get(ino, &to, &mut count);
            println!("{} files, {} bytes, to {to}", count.0, count.1);
        }
    }
}
