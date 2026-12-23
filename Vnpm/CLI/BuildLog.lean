import Vnpm.Lifecycle.Build
import Vnpm.CLI.ScriptLog

namespace Vnpm.CLI.BuildLog

open Config Lifecycle.Review Lifecycle.Build

def suggest (xs : List Entry) :=
  let names := xs.map (fun e => e.display.1)
  "npm config set allow-scripts=" ++ String.intercalate "," names ++ " --location=user"

def strictTextWithCount (count : String) (rows : List String) (help : String) :=
  let heading := "--strict-allow-scripts: " ++ count ++
    " package(s) have install scripts not covered by allowScripts:"
  String.intercalate "\n" (heading :: rows ++ [help])

def strictText (rows : List String) (help : String) :=
  strictTextWithCount (toString rows.length) rows help

def strictError (cfg : Layers) (rows : List String) (help : String) :=
  commandError cfg "ESTRICTALLOWSCRIPTS" (strictText rows help)

def oneOffHelp :=
  "Pass --allow-scripts=<pkg> for one-off approval, or bypass this check with --dangerously-allow-all-scripts."

def strict (cfg : Layers) (xs : List Entry) (oneOff := false) : Option Result := Id.run do
  if xs.isEmpty then return none
  let rows := xs.map fun e =>
    let name := if e.node.packageName.isEmpty then e.node.name else e.node.packageName
    "  " ++ label name e.node.version ++ " (" ++ describe e.scripts ++ ")"
  let help := if oneOff then oneOffHelp
    else if cfg.isGlobal then
    "Allow them with `--allow-scripts`, persist them with `" ++ suggest xs ++
      "`, or bypass this check with `--dangerously-allow-all-scripts`."
    else "Approve them with `npm install-scripts approve`, deny them with " ++
      "`npm install-scripts deny`, or bypass this check with `--dangerously-allow-all-scripts`."
  return some (strictError cfg rows help)

def lateHelp (keys : List String) :=
  let sources := if keys.isEmpty then "" else "\nMatching source policy keys:\n" ++ String.intercalate "\n" keys
  "Review the listed scripts and update the applicable install-script policy before retrying." ++ sources

def lateText (blocked : List Item) (links : Bool) :=
  let name := fun (x : Item) =>
    let (n,v) := Lifecycle.ScriptIdentity.display x.identity x.target.name x.target.version
    (if n.isEmpty then x.target.location else n,v)
  let rows := blocked.map fun x =>
    let (n,v) := name x
    "  " ++ label n v ++ " (" ++ describe (commands x links) ++ ")"
  let keys := (blocked.filterMap fun x => (Lifecycle.ScriptIdentity.sourceKey x.identity).map
    (fun key => "  " ++ (name x).1 ++ ": " ++ key)).eraseDups
  strictText rows (lateHelp keys)

def late (cfg : Layers) (o : Settings) (xs : List Item) (links : Bool) : Option Result := Id.run do
  let blocked := xs.filter (unreviewed o links)
  if blocked.isEmpty then return none
  return some (commandError cfg "ESTRICTALLOWSCRIPTS" (lateText blocked links))

def blockedMessage (xs : List Entry) : String :=
  toString xs.length ++ (if xs.length == 1 then " package had" else " packages had") ++
    " install scripts blocked because they are not covered by allowScripts"

def rebuilt (cfg : Layers) (xs : List Entry) : Result :=
  let help := if cfg.isGlobal then "Run `" ++ suggest xs ++ "` to allow their scripts."
    else "Run `npm install-scripts ls` to review."
  let stderr := if xs.isEmpty then "" else
    Install.Command.warning cfg "rebuild" (blockedMessage xs ++ ". " ++ help)
  {Result.output "rebuilt dependencies successfully" with stderr}

def terminated (cfg : Layers) (signal : String) : Result :=
  let summary := "process terminated"
  let out := if cfg.flag "json" then jsonError "" summary signal else ""
  let err := logLines cfg "error" summary ++ ScriptLog.line cfg "error" "signal" signal ++ exitLog cfg
  {exitCode := 1, stdout := out, stderr := err}

end Vnpm.CLI.BuildLog
