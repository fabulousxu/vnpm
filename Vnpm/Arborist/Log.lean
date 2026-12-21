import Vnpm.Arborist.Command

namespace Vnpm.Arborist.Log

open Inspect

inductive Level where
  | silly | verbose | info | http | notice | warn | error
  deriving Repr, DecidableEq

def levels := ["silly","verbose","info","http","notice","warn","error","silent"]

def Level.name : Level → String
  | .silly => "silly"
  | .verbose => "verbose"
  | .info => "info"
  | .http => "http"
  | .notice => "notice"
  | .warn => "warn"
  | .error => "error"

/-- Forced timings can cross a severity threshold, but there is no listener
    for a silent console. A logfile always receives every emitted level. -/
def visible (threshold : String) (l : Level) (force : Bool) :=
  threshold != "silent" && (force || decide (levels.idxOf threshold ≤ levels.idxOf l.name))

def format (pid : UInt32) (l : Level) (color : Bool) (body : String) : String :=
  let lead := toString pid ++ " " ++ (piece l.name "35" color).text ++ " "
  lead ++ String.intercalate ("\n" ++ lead) (body.trimAscii.toString.splitOn "\n") ++ "\n"

def options (o : Options) (color : Bool) : String :=
  let rows := o.arb.fields.map fun (k,v) =>
    let val := if k == "before" && v.string?.isSome then piece (v.string?.getD "") "35" color
      else render color 1 v 10
    property color k val
  o.name ++ " " ++ (collection rows 0 false false).text

def timing (name : String) (ns : Nat) (color : Bool) : String :=
  "timeEnd " ++ (piece (name ++ " " ++ duration ns true) "2" color "22").text

def dangling (name : String) (color : Bool) : String :=
  "timeError " ++ (piece "Dangling timer:" "31" color).text ++ " " ++ name

def failure (path : String) (err : Graph.Error) (color : Bool) : String :=
  let base := "Error: " ++ err.message
  let code := if err.code.isEmpty then [] else [("code", Json.str err.code)]
  let rows := if err.code == "ENOENT" then
    [("errno", Json.num (-2))] ++ code ++ [("syscall", .str "lstat"), ("path", .str path)]
    else code
  if rows.isEmpty then base else
    base ++ " {\n" ++ String.intercalate ",\n" (rows.map fun (k,v) =>
      "  " ++ k ++ ": " ++ value v color) ++ "\n}"

end Vnpm.Arborist.Log
