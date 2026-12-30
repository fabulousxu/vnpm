import Vnpm.CLI.Argv

open Vnpm.CLI Vnpm.Config

namespace Tests.Argv

private def expect (words : List String) (opts : Bindings) (pos : List String)
    (warnings : List String := []) : IO Unit := do
  match Argv.parse words with
  | .error e => throw <| IO.userError s!"unexpected parse failure for {repr words}: {e}"
  | .ok actual =>
    let expected : Argv := ⟨opts.reverse, pos, warnings⟩
    unless actual == expected do
      throw <| IO.userError s!"{repr words}: expected {repr expected}, got {repr actual}"

private def reject (words : List String) (message : String) : IO Unit := do
  match Argv.parse words with
  | .error e =>
    unless e == message do throw <| IO.userError s!"expected {message}, got {e}"
  | .ok _ => throw <| IO.userError s!"unexpected parse success for {repr words}"

def run : IO Unit := do
  -- Config.loadCLI, nopt negations with a second type or explicit domain.
  expect ["--no-local-address", "null", "get"] [("local-address", .flag false)] ["null","get"]
  expect ["--no-no-local-address=null"] [("local-address", .flag true)] ["null"]
  let .ok (connected,_) := Argv.parseTraced ["--no-local-address","null","get"] ["127.0.0.1"] |
    throw (IO.userError "local address arguments")
  unless connected.options == [("local-address",.null)] && connected.positional == ["get"] do
    throw (IO.userError "nullable address union")
  expect ["--no-depth", "-2", "ls"] [("depth", .number (-2))] ["ls"]
  expect ["--no-diff", "--diff", "--", "--global"] [("diff", .text "--diff")] ["--global"]
  expect ["--no-no-omit=dev", "--no-omit", "prod"]
    [("omit", .text "dev"), ("omit", .flag false)] ["prod"]
  expect ["--no-script-shell", "-x", "run"]
    [("script-shell", .flag false), ("x", .flag true)] ["run"]
    ["\"run\" is being parsed as a normal command line argument."]
  expect ["--no-access", "restricted", "get"] [("access", .text "restricted")] ["get"]
  -- Config.test 'invalid single hyphen errors' and 'abbreviation expansion errors'.
  reject ["-ws", "-iwr"] "-iwr is not a valid single-hyphen cli flag. Did you mean --iwr?"
  reject ["--bef", "2020-01-01"] "Invalid abbreviated flag \"--bef\". Did you mean \"--before\"?"
  -- Config.test 'positional arg is collected as unknown cli config'.
  expect ["--something", "extra"] [("something", .flag true)] ["extra"]
    ["\"extra\" is being parsed as a normal command line argument."]
  expect ["-glp", "ls", "-w", "a", "--workspace=b", "--", "-v", "--", "a=b"]
    [("global", .flag true), ("long", .flag true), ("parseable", .flag true),
     ("workspace", .text "a"), ("workspace", .text "b")] ["ls", "-v", "--", "a=b"]
  expect ["--json", "false", "prefix", "--no-global=false", "--no-no-save"]
    [("json", .flag false), ("global", .flag true), ("save", .flag true)] ["prefix"]
  expect ["--message=a=b", "version", "--quiet", "---", "--json"]
    [("message", .text "a=b"), ("loglevel", .text "warn")] ["version", "--json"]
  expect ["root", "--prefix", "-v"] [("prefix", .text "-v")] ["root"]
  expect ["--version", "--no-version", "-v"] [("version", .flag true),
    ("version", .flag false), ("version", .flag true)] []
  expect ["--foo=bar", "--color=always", "--no-yes", "-"]
    [("foo", .text "bar"), ("color", .text "always"), ("yes", .flag false)] ["-"]
  IO.println "Argument scanning tests passed."

end Tests.Argv
