import Vnpm.CLI.Diagnostics
import Vnpm.Config.Redact

namespace Vnpm.CLI.ScriptLog

open Config

private def style (text code : String) (color : Bool) (reset := "39") : String :=
  if !color || text.isEmpty then text else "\x1b[" ++ code ++ "m" ++ text ++ "\x1b[" ++ reset ++ "m"

def line (cfg : Layers) (level key text : String) (numeric := false) : String := Id.run do
  let filter := cfg.string "loglevel"
  if filter == "silent" || (level == "notice" && ["error", "warn"].contains filter) then return ""
  let color := cfg.string "color" == "always"
  let lead := [style (cfg.string "heading" "npm") "1" color "22",
    style level (if level == "notice" then "96" else "31") color, style key "94" color]
  let label := String.intercalate " " (lead.filter (!·.isEmpty))
  return String.join ((text.splitOn "\n").map fun t =>
    label ++ (if t.isEmpty then "" else " " ++ style t "33" (color && numeric)) ++ "\n")

def notice (cfg : Layers) (text : String) : String := line cfg "notice" "run" text

def captured (cfg : Layers) (lines : List String) : String :=
  String.join (lines.map fun text => line cfg "error" "" (text.replace "\r\n" "\n"))

def failure (cfg : Layers) (dir shell script : String) (status : UInt32)
    (lines : List String := []) : Result :=
  let detail := shell ++ " -c " ++ redact script
  let summary := "command failed"
  let json := Json.obj [("error", .obj [("code", .num status.toNat), ("summary", .str summary),
    ("detail", .str (String.intercalate "\n" (detail :: lines)))])]
  let footer := if cfg.string "logs-max" == "0" then
      line cfg "error" "" "Log files were not written due to the config logs-max=0" else ""
  { exitCode := status
    stdout := if cfg.flag "json" then json.render "  " ++ "\n" else ""
    stderr := line cfg "error" "code" (toString status) true ++ line cfg "error" "path" dir ++
      line cfg "error" "" summary ++ line cfg "error" "command" detail ++ captured cfg lines ++ footer }

def signalFailure (cfg : Layers) (dir shell script sig : String) (lines : List String := []) : Result :=
  let command := shell ++ " -c " ++ redact script
  let summary := "command failed"
  let out := if cfg.flag "json" then jsonError "" summary (String.intercalate "\n" (sig :: command :: lines)) else ""
  let log := line cfg "error"
  let err := log "path" dir ++ log "" summary ++ log "signal" sig ++ log "command" command ++
    captured cfg lines ++ exitLog cfg
  {exitCode := 1, stdout := out, stderr := err, errorCode := sig}

def missing (cfg : Layers) (dir shell : String) : Result :=
  let summary := "spawn " ++ shell ++ " ENOENT"
  let detail := "This is related to npm not being able to find a file."
  let messages := [("code","ENOENT"), ("syscall","spawn " ++ shell), ("path",dir), ("errno","-2"),
    ("enoent",summary), ("enoent",detail), ("enoent","")]
  let diagnostic := messages.map fun (key,text) => line cfg "error" key text (key == "errno")
  { exitCode := 254, errorCode := "ENOENT"
    stdout := if cfg.flag "json" then jsonError "ENOENT" summary detail else ""
    stderr := String.join diagnostic ++ exitLog cfg }

end Vnpm.CLI.ScriptLog
