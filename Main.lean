import Vnpm.CLI.Dispatch

open Vnpm Vnpm.CLI

def main (args : List String) : IO UInt32 := do
  match Argv.parse args with
  | .error msg => (Result.configError msg).emit
  | .ok parsed =>
    match ← Runtime.load (← Runtime.context) parsed with
    | .error msg => (Result.configError msg).emit
    | .ok loaded => (← dispatch loaded parsed).emit
