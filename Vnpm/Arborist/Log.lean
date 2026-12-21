import Vnpm.Arborist.Command
import Vnpm.Arborist.IntegrityError
import Vnpm.Resolver.Progress
import Vnpm.Config.Redact
import Vnpm.Registry.Address
import Vnpm.Registry.PickDetail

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

/-- Startup logs are emitted before validating URLs. Never echo
    credentials or a registry URL containing userinfo, a query or fragment. -/
def concealed (key : String) (v : Json) : Bool :=
  let lower := key.toLower
  (lower == "auditregistry" && (v.string?.bind Registry.Address.parse).isNone) ||
    (key != "_" && Config.protectedKey key) ||
    ["token","authtoken","otp","password","auth","authorization","cert","key"].contains lower ||
    (lower.endsWith "registry" && ["@", "?", "#"].any (fun (s : String) => v.render.contains s))

def displayOption (key : String) (v : Json) : Json :=
  if concealed key v then .str "***" else v

def options (o : Options) (color : Bool) : String :=
  let rows := o.arb.fields.map fun (k,raw) =>
    let v := displayOption k raw
    let val := if k == "before" && v.string?.isSome then piece (v.string?.getD "") "35" color
      else render color 1 v 10
    property color k val
  o.name ++ " " ++ (collection rows 0 false false).text

def placement (item : Resolver.Progress.Placement) : String :=
  let target := if item.target.isEmpty then "ROOT" else item.target
  let spec := if item.want.isEmpty then "*" else Config.redact item.want
  "placeDep " ++ target ++ " " ++ item.name ++ "@" ++ item.version ++ " " ++ item.decision ++
    " for: " ++ item.source ++ " want: " ++ spec

def timing (name : String) (ns : Nat) (color : Bool) : String :=
  "timeEnd " ++ (piece (name ++ " " ++ duration ns true) "2" color "22").text

def dangling (name : String) (color : Bool) : String :=
  "timeError " ++ (piece "Dangling timer:" "31" color).text ++ " " ++ name

structure Context where
  requiredBy : Option String := none
  invalid : Option (Nat × String) := none
  selection : Option Registry.Pick.Detail := none
  exception : Option String := none
  mismatch : Option (String × Integrity.Hash) := none
  script : List (String × Option Json) := []

def requester (owner : Option String) : Json.Fields :=
  match owner with
  | none => []
  | some location => [("requiredBy", .str (if location.isEmpty then "." else location))]

def errorName (code : String) : String :=
  match code with
  | "ENOTCACHED" => "NotCachedError"
  | "ERMARGS" | "EUPDATEARGS" => "TypeError"
  | "EJSONPARSE" => "JSONParseError"
  | _ => "Error"

def openHeader := "Could not read package.json: Error: ENOENT: no such file or directory, open '"

/-- Extract only an entire, recognized file diagnostic. A path may itself
    contain apostrophes, commas and whitespace. -/
def fileInfo (root message : String) : String × String :=
  if message.startsWith openHeader && message.endsWith '\'' then
    ("open", ((message.drop openHeader.length).dropEnd 1).toString)
  else ("lstat", root)

def errorFields (path : String) (err : Graph.Error) (extra : Context) : Json.Fields :=
  let code := if err.code.isEmpty then [] else [("code", Json.str err.code)]
  let fields := if err.code == "ENOENT" then
      let (op, file) := fileInfo path err.message
      [("errno", Json.num (-2))] ++ code ++ [("syscall", .str op), ("path", .str file)]
    else if err.code == "EJSONPARSE" then
      (extra.invalid.map fun (pos, _) => ("position", Json.num ⟨pos,0⟩)).toList ++ code
    else code
  fields ++ requester extra.requiredBy

/-- Node's default maxArrayLength applies to each of the two error
    renderings. Group the visible values before appending the count. -/
def shownVersions (versions : List String) :=
  (versions.take 100, versions.length - 100)

def pickRows (detail : Registry.Pick.Detail) (code : String) (color brief : Bool) : List String :=
  let quoted := fun s => value (some (.str s)) color
  let (versions,omitted) := shownVersions detail.versions
  let rows := versions.map fun s => piece (quote s) "32" color
  let list := "  versions: " ++ (collection rows 1 true false (omitted := omitted)).text
  ["  type: " ++ quoted detail.kind, "  wanted: " ++ quoted detail.wanted] ++
    if code == "ENOVERSIONS" then
      let date := match detail.before with
        | some ms => (piece (Registry.ReleaseTime.iso ms) "35" color).text
        | none => value (some .null) color
      ["  before: " ++ date,list]
    else
      let tags := match detail.tags with
        | none => value none color
        | some raw => (render color 1 raw (if brief then 2 else 10)).text
      [list,"  distTags: " ++ tags,"  defaultTag: " ++ quoted detail.defaultTag]

def failure (path : String) (err : Graph.Error) (color : Bool) (extra : Context := {}) (brief := false) : String :=
  let header := (extra.selection.map (·.name)).getD (errorName err.code)
  let base := extra.exception.getD header ++ ": " ++ err.message
  let field := fun (k,v) => "  " ++ k ++ ": " ++ value v color
  let rows := (errorFields path err {extra with requiredBy := none}).map field
  let rows := rows ++ (extra.selection.map (pickRows · err.code color brief)).getD [] ++
    (requester extra.requiredBy).map field
  let rows := rows ++ extra.script.map fun (name, item) =>
    let text := match item with
      | none => value none color
      | some v => (render color 1 v (if brief then 2 else 10)).text
    "  " ++ name ++ ": " ++ text
  let rows := if err.code == "EJSONPARSE" then
      rows ++ (extra.invalid.map fun (_, msg) => "  systemError: SyntaxError: " ++ msg).toList
    else rows
  let rows := match extra.mismatch with
    | some (expected, actual) => rows ++ IntegrityError.rows expected actual color brief
    | none => rows
  if rows.isEmpty then base else
    base ++ " {\n" ++ String.intercalate ",\n" rows ++ "\n}"

end Vnpm.Arborist.Log
