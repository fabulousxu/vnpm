import Vnpm.CLI.Diagnostics
import Vnpm.Config.Redact

namespace Vnpm.CLI.PackageError

open Config

private def report (cfg : Layers) (code summary detail : String) (messages : List String)
    (status : UInt32) : Result :=
  let lines := ("code " ++ code) :: messages
  { exitCode := status
    stdout := if cfg.flag "json" then jsonError code summary detail else ""
    stderr := String.join (lines.map (logLines cfg "error")) ++ exitLog cfg }

def missing (cfg : Layers) (path : String) : Result :=
  let msg := "Could not read package.json: Error: ENOENT: no such file or directory, open '" ++
      path ++ "'"
  let detail := "This is related to npm not being able to find a file."
  report cfg "ENOENT" msg detail ["syscall open", "path " ++ path, "errno -2",
    "enoent " ++ msg, "enoent " ++ detail, "enoent"] 254

def directory (cfg : Layers) : Result :=
  let msg := "Could not read package.json: Error: EISDIR: illegal operation on a directory, read"
  report cfg "EISDIR" msg "" ["syscall read", "errno -21", msg] 235

def malformed (cfg : Layers) (reason : String) : Result :=
  let msg := "Invalid package.json: JSONParseError: " ++ redact reason
  let one := "Failed to parse JSON data."
  let two := "Note: package.json must be actual JSON, not just JavaScript."
  report cfg "EJSONPARSE" msg (one ++ "\n" ++ two)
    (["JSON.parse " ++ msg, "JSON.parse " ++ one, "JSON.parse " ++ two]) 1

end Vnpm.CLI.PackageError
