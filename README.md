# Koni

My some sort of own small testing-language, just a mixed syntax of Typescript and Elixir and Rust. 

- Source files use `.koni` and `.konis` (module and script)

## Current features

Example:

```koni
record User {
  name: String;
  age: Int;
}

fn main() -> Int {
  let user: User = User { name: "Ada", age: 36 };
  print(user.name);
  return user.age;
}
```

## Commands

The compiler is built automatically on first run (requires Elixir). No manual build step needed.

Run a program:

```bash
koni run examples/hello.koni
```

Other commands:

```bash
koni check examples/hello.koni       # type-check only
koni transpile examples/hello.koni   # print emitted Erlang term
koni init myapp                      # scaffold a new project in ./myapp/
koni version                         # print compiler version
koni help                            # list commands
```

## Make `koni` global

Option 1:

```bash
export PATH="/absolute/path/to/koni/bin:$PATH"
```

Option 2:

```bash
ln -sf /absolute/path/to/koni/bin/koni ~/.local/bin/koni
chmod +x /absolute/path/to/koni/bin/koni
```

## Runtime prerequisites

- Elixir (includes `mix`) — https://elixir-lang.org/install.html
- Erlang with `escript` (bundled with Elixir)