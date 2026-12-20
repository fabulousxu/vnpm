import Vnpm.CLI.Command

/-- The npm compatibility target. The vnpm project version lives in lakefile.toml. -/
def npmVersion := "12.2.3"

def main (args : List String) : IO UInt32 := do
  match args with
  | ["-v"] | ["--version"] =>
    IO.println npmVersion
    return 0
  | [] => IO.eprintln "vnpm: expected a command"
  | raw :: _ =>
    match Vnpm.CLI.resolve? raw with
    | some name => IO.eprintln s!"vnpm: command '{name}' is not implemented"
    | none => IO.eprintln "vnpm: unknown command or unsupported option"
  return 1
