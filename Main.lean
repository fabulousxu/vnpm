import Vnpm.CLI.Argv
import Vnpm.CLI.Command
import Vnpm.CLI.Result

open Vnpm.CLI

def main (args : List String) : IO UInt32 := do
  let result : Result := match Argv.parse args with
    | .error msg => .configError msg
    | .ok parsed =>
      if parsed.isVersion then .output npmVersion
      else match parsed.command with
        | [] => .failure "vnpm: expected a command"
        | raw :: _ =>
          match resolve? raw with
          | some name => .failure s!"vnpm: command '{name}' is not implemented"
          | none => .failure "vnpm: unknown command or unsupported option"
  result.emit
