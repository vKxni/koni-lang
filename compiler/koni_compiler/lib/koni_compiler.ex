defmodule KoniCompiler do
  alias Koni.{Parser, TypeChecker, Emitter}

  def main(argv) do
    case argv do
      ["run", file | _] -> cmd_run(file)
      ["check", file | _] -> cmd_check(file)
      ["transpile", file | _] -> cmd_transpile(file)
      ["init", name | _] -> cmd_init(name)
      ["version" | _] -> IO.puts("koni 0.2.0 (Elixir/Erlang runtime)")
      ["help" | _] -> print_help()
      [cmd | _] -> die("Unknown command '#{cmd}'. Run 'koni help'.")
      [] -> print_help()
    end
  end

  # commands are here
  defp cmd_check(file) do
    with {:ok, program} <- compile_file(file, type_check: true) do
      rec_count = length(program.records)
      fn_count = length(program.functions)
      IO.puts("ok: #{rec_count} record(s), #{fn_count} function(s)")
    else
      {:error, msg} -> die(msg)
    end
  end

  defp cmd_transpile(file) do
    with {:ok, program} <- compile_file(file, type_check: true) do
      IO.write(Emitter.emit(program))
    else
      {:error, msg} -> die(msg)
    end
  end

  defp cmd_run(file) do
    with {:ok, program} <- compile_file(file, type_check: true) do
      term = Emitter.emit(program)
      tmp = System.tmp_dir!() |> Path.join("koni_#{:os.getpid()}.term")
      File.write!(tmp, term)

      runtime = runtime_path()

      case System.cmd("escript", [runtime, tmp], stderr_to_stdout: true) do
        {output, 0} ->
          IO.write(output)

        {output, code} ->
          IO.write(output)
          System.halt(code)
      end
    else
      {:error, msg} -> die(msg)
    end
  end

  defp cmd_init(name) do
    dir = Path.expand(name)
    File.mkdir_p!(dir)

    main_src = """
    fn main() -> Void {
      let msg: String = "Hello from #{name}!";
      print(msg);
    }
    """

    http_src = """
    fn fetch(url: String) -> HttpResponse {
      let resp: HttpResponse = http_get(url);
      print(resp.status);
      print(resp.body);
      return resp;
    }
    """

    File.write!(Path.join(dir, "main.koni"), main_src)
    File.write!(Path.join(dir, "http.konis"), http_src)
    IO.puts("Created project '#{name}'/")
    IO.puts("  #{name}/main.koni")
    IO.puts("  #{name}/http.konis")
  end

  defp compile_file(path, opts) do
    with {:ok, source} <- read_file(path),
         {:ok, program} <- Parser.parse(source) do
      if Keyword.get(opts, :type_check, false) do
        TypeChecker.check(program)
      else
        {:ok, program}
      end
    end
  end

  defp read_file(path) do
    case File.read(path) do
      {:ok, src} -> {:ok, src}
      {:error, reason} -> {:error, "Cannot read '#{path}': #{:file.format_error(reason)}"}
    end
  end

  defp runtime_path do
    # Prefer resolving relative to the running escript location.
    # This makes `koni run ...` work from any current directory.
    script_dir = escript_dir()

    candidates = [
      Path.join([script_dir, "..", "..", "runtime", "erlang", "koni_runtime.escript"]),
      Path.join([priv_dir(), "..", "..", "runtime", "erlang", "koni_runtime.escript"]),
      Path.join([File.cwd!(), "..", "..", "runtime", "erlang", "koni_runtime.escript"]),
      Path.join([File.cwd!(), "runtime", "erlang", "koni_runtime.escript"])
    ]

    Enum.find_value(candidates, fn p ->
      expanded = Path.expand(p)
      if File.exists?(expanded), do: expanded
    end) || die("Cannot find koni_runtime.escript")
  end

  defp escript_dir do
    case :escript.script_name() do
      name when is_list(name) and name != [] ->
        name
        |> List.to_string()
        |> Path.dirname()

      _ ->
        File.cwd!()
    end
  end

  defp priv_dir do
    case :code.priv_dir(:koni_compiler) do
      {:error, _} -> File.cwd!()
      dir -> to_string(dir)
    end
  end

  defp print_help do
    IO.puts("""
    koni — the Koni language compiler & runtime

    Usage:
      koni run <file.koni|file.konis>    Compile and run a Koni file
      koni check <file>                  Type-check without running
      koni transpile <file>              Print Erlang IR to stdout
      koni init <name>                   Scaffold a new project
      koni version                       Print version
      koni help                          Show this message
    """)
  end

  defp die(msg) do
    IO.puts(:stderr, "koni error: #{msg}")
    System.halt(1)
  end
end
