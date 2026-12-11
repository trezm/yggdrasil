import 'dart:io';

/// Creates a git repository with `main` and a `feature` branch that changes
/// Rust (an `impl` with methods, a struct field, a deleted function),
/// TypeScript (a class, arrow functions, an interface), Python (a class,
/// functions, an import) and a README. Returns its directory; the caller
/// deletes it.
///
/// Expected call trees (design §1.2–1.3), largest first:
/// - `Server::run` → `Server::log_start` (`self.` call), `handle` (bare
///   call) → `validate` (bare call), `legacy_log` (removed; called at base)
/// - `main` (Python) → `Report.__init__` (constructor call `Report(...)`),
///   `Report.render` (`report.render()`) → `format_row`
/// - `Client.fetchUser` → `normalizeId`, `Client.url` (`this.`),
///   `parseUser` (arrow function)
/// - `Server::new` and `defaults` alone (`defaults` is long and changes only
///   on its last entry, so its first rows lie outside every hunk).
Future<Directory> createPolyglotRepo() async {
  final dir = await Directory.systemTemp.createTemp('ygg_polyglot');
  Future<void> git(List<String> args) async {
    final r = await Process.run('git', [
      '-c',
      'user.name=Fixture',
      '-c',
      'user.email=fixture@example.com',
      '-c',
      'commit.gpgsign=false',
      ...args,
    ], workingDirectory: dir.path);
    if (r.exitCode != 0) throw StateError('git $args: ${r.stderr}');
  }

  void write(Map<String, String?> files) {
    for (final MapEntry(key: path, value: text) in files.entries) {
      final f = File('${dir.path}/$path');
      if (text == null) {
        f.deleteSync();
      } else {
        f.parent.createSync(recursive: true);
        f.writeAsStringSync(text);
      }
    }
  }

  await git(['init', '--quiet', '--initial-branch=main']);
  write(_base);
  await git(['add', '-A']);
  await git(['commit', '--quiet', '-m', 'Initial version']);
  await git(['checkout', '--quiet', '-b', 'feature']);
  write(_head);
  await git(['add', '-A']);
  await git(['commit', '--quiet', '-m', 'Validate requests and add emails']);
  return dir;
}

const _base = <String, String>{
  'README.md': '# Demo\n\nA small service.\n',
  'src/server.rs': '''
pub struct Server {
    port: u16,
}

impl Server {
    pub fn new(port: u16) -> Self {
        Server { port }
    }

    pub fn run(&self) {
        let req = self.accept();
        handle(req);
    }

    fn accept(&self) -> String {
        String::from("GET /")
    }
}

fn handle(req: String) {
    legacy_log(&req);
    println!("{}", req);
}

fn legacy_log(msg: &str) {
    eprintln!("{}", msg);
}

fn defaults() -> Vec<(&'static str, u32)> {
    vec![
        ("timeout", 30),
        ("retries", 3),
        ("backlog", 128),
        ("workers", 4),
        ("queue", 64),
        ("buffer", 4096),
        ("keepalive", 75),
    ]
}
''',
  'web/client.ts': '''
export interface User {
  id: string;
  name: string;
}

export class Client {
  constructor(private base: string) {}

  async fetchUser(id: string): Promise<User> {
    const res = await fetch(this.url(`/users/\${id}`));
    return parseUser(await res.json());
  }

  url(path: string): string {
    return this.base + path;
  }
}

const parseUser = (raw: any): User => ({ id: raw.id, name: raw.name });

export const formatName = (u: User) => u.name;
''',
  'tools/report.py': '''
import json


class Report:
    def __init__(self, rows):
        self.rows = rows

    def render(self):
        lines = [format_row(r) for r in self.rows]
        return "\\n".join(lines)


def format_row(row):
    return f"{row['name']}: {row['value']}"


def main():
    report = Report(json.load(open("data.json")))
    print(report.render())
''',
};

const _head = <String, String>{
  'README.md': '# Demo\n\nA small service that validates its requests.\n',
  'src/server.rs': '''
pub struct Server {
    port: u16,
    host: String,
}

impl Server {
    pub fn new(port: u16) -> Self {
        Server { port, host: String::from("localhost") }
    }

    pub fn run(&self) {
        self.log_start();
        let req = self.accept();
        handle(req);
    }

    fn log_start(&self) {
        println!("listening on {}:{}", self.host, self.port);
    }

    fn accept(&self) -> String {
        String::from("GET /")
    }
}

fn handle(req: String) {
    if !validate(&req) {
        return;
    }
    println!("{}", req);
}

fn validate(req: &str) -> bool {
    req.starts_with("GET ")
}

fn defaults() -> Vec<(&'static str, u32)> {
    vec![
        ("timeout", 30),
        ("retries", 3),
        ("backlog", 128),
        ("workers", 4),
        ("queue", 64),
        ("buffer", 4096),
        ("keepalive", 90),
    ]
}
''',
  'web/client.ts': '''
export interface User {
  id: string;
  name: string;
  email?: string;
}

export class Client {
  constructor(private base: string) {}

  async fetchUser(id: string): Promise<User> {
    const key = normalizeId(id);
    const res = await fetch(this.url(`/users/\${key}`));
    return parseUser(await res.json());
  }

  url(path: string): string {
    return this.base.replace(/\\/\$/, "") + path;
  }
}

const normalizeId = (id: string) => id.trim().toLowerCase();

const parseUser = (raw: any): User => ({
  id: raw.id,
  name: raw.name,
  email: raw.email ?? undefined,
});

export const formatName = (u: User) => u.name;
''',
  'tools/report.py': '''
import json
import sys


class Report:
    def __init__(self, rows):
        self.rows = sorted(rows, key=lambda r: r["name"])

    def render(self):
        lines = [format_row(r) for r in self.rows]
        return "Report\\n" + "\\n".join(lines)


def format_row(row):
    return f"{row['name']}: {row['value']:.2f}"


def main():
    report = Report(json.load(open(sys.argv[1])))
    print(report.render())
''',
};
