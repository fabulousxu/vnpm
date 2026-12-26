import Vnpm.CLI.ScriptLog

namespace Vnpm.CLI.PackageError

open Config

private def report (cfg : Layers) (code summary detail : String) (messages : List (String × String))
    (status : UInt32) : Result :=
  let lines := (("code",code) :: messages).map fun (key,value) =>
    ScriptLog.line cfg "error" key value (key == "errno")
  { exitCode := status
    stdout := if cfg.flag "json" then jsonError code summary detail else ""
    stderr := String.join lines ++ exitLog cfg }

def missingAt (cfg : Layers) (path syscall lead : String) : Result :=
  let msg := lead ++ "ENOENT: no such file or directory, " ++ syscall ++ " '" ++ path ++ "'"
  let detail := "This is related to npm not being able to find a file."
  report cfg "ENOENT" msg detail [("syscall",syscall), ("path",path), ("errno","-2"),
    ("enoent",msg), ("enoent",detail), ("enoent","")] 254

def missing (cfg : Layers) (path : String) (wrapped := true) : Result :=
  missingAt cfg path "open" (if wrapped then "Could not read package.json: Error: " else "")

def statMissing (cfg : Layers) (path : String) : Result :=
  missingAt cfg path "lstat" ""

def syscallError (cfg : Layers) (path syscall code reason : String) (errno : Nat) (lead := "") : Result :=
  let msg := lead ++ code ++ ": " ++ reason ++ ", " ++ syscall ++ " '" ++ path ++ "'"
  report cfg code msg "" [("syscall",syscall), ("path",path), ("errno","-" ++ toString errno),
    ("",msg)] (256 - errno).toUInt32

def openError (cfg : Layers) (path code reason : String) (errno : Nat) (wrapped := false) : Result :=
  syscallError cfg path "open" code reason errno (if wrapped then "Could not read package.json: Error: " else "")

def directory (cfg : Layers) (wrapped := true) (customLead : Option String := none) : Result :=
  let lead := customLead.getD (if wrapped then "Could not read package.json: Error: " else "")
  let msg := lead ++ "EISDIR: illegal operation on a directory, read"
  report cfg "EISDIR" msg "" [("syscall","read"), ("errno","-21"), ("",msg)] 235

def malformed (cfg : Layers) (reason : String) (wrapped := true) : Result :=
  let lead := if wrapped then "Invalid package.json: JSONParseError: " else ""
  let msg := lead ++ redact reason
  let one := "Failed to parse JSON data."
  let two := "Note: package.json must be actual JSON, not just JavaScript."
  report cfg "EJSONPARSE" msg (one ++ "\n" ++ two)
    [("JSON.parse",msg), ("JSON.parse",one), ("JSON.parse",two)] 1

end Vnpm.CLI.PackageError
