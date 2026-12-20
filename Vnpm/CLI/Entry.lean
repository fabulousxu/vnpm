import Vnpm.CLI.Dispatch
import Vnpm.CLI.Display

namespace Vnpm.CLI

def entry (args : List String) : IO UInt32 := do
  match Argv.parse args with
  | .error msg => (Result.configError msg).emit
  | .ok parsed =>
    match ← Runtime.load (← Runtime.context) parsed with
    | .error msg => (Result.configError msg).emit
    | .ok loaded =>
      let result ← dispatch loaded parsed args
      {result with stdout := Display.format result.stdout, stderr := Display.format result.stderr}.emit

end Vnpm.CLI
