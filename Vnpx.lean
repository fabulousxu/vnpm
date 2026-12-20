import Vnpm.CLI.Entry
import Vnpm.CLI.Npx

def main (args : List String) : IO UInt32 := do
  let request := Vnpm.CLI.Npx.rewrite args
  Vnpm.Runtime.Script.diagnostic request.warning
  Vnpm.CLI.entry request.args
