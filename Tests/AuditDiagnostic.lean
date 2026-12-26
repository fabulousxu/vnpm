import Lean.Data.Json
import Vnpm.Runtime.AuditClient
import Vnpm.Install.QuickAudit

namespace Tests.AuditDiagnostic

open Vnpm Audit.Diagnostic

-- test/lib/utils/audit-error.js: compare the helper before the CLI's
-- exit handler appends its error object to buffered JSON.
private def message (j : Json) : Message :=
  {message := j.text "message", details := some {
    method := j.text "method", uri := j.text "uri", headers := j.get "headers"
    statusCode := j.get "statusCode", body := j.get "body"}}

def probe (input : String) : Lean.Json := Id.run do
  let .ok row := Json.parse input | return .null
  let answer : Except Message Unit := match row.get? "error" with
    | some err => .error (message err)
    | none => .ok ()
  let json := row.get "json" == .bool true
  match Audit.Diagnostic.select (row.text "command" == "audit") answer with
  | .ok result => return .arr #[.bool result.isNone, .null, .arr #[]]
  | .error issue =>
    let kind := if json then "buffer" else "standard"
    return .arr #[.null, .str failureText, .arr #[
      .arr #[.str "log", .str "warn", .str "audit", .str (Config.redact issue.message)],
      .arr #[.str "output", .str kind, .str (issue.output json false)]]]

def run : IO Unit := do
  -- A non-audit operation returns a flag and emits no endpoint warning.
  -- It does not disturb the install summary already produced by npm.
  let .ok summary := Install.QuickAudit.output {} false (some {}) [] {} {} 0 false |
    throw (IO.userError "empty installation summary")
  unless summary.stdout.contains "up to date" && summary.stdout.contains "found 0 vulnerabilities" &&
      summary.stderr.isEmpty && summary.exitCode == 0 do
    throw (IO.userError "install summary missing")
  let details : Details := {
    method := "POST", uri := "https://username:password@example.com/not/a/registry"
    headers := .obj [("head", .arr [.str "ers"])], statusCode := .str "420"
    body := .obj [("response", .str "body")]}
  let err : Message := ⟨"message", some details⟩
  for (r,expected) in [(Except.ok (),false), (.error err,true)] do
    let .ok selected := Audit.Diagnostic.select false r | throw (IO.userError "optional audit threw")
    unless selected.isNone == expected do throw (IO.userError "optional audit error flag")
  let .error thrown := Audit.Diagnostic.select (α := Unit) true (.error err) |
    throw (IO.userError "required audit ignored endpoint error")
  let expected := r#"{
  "message": "message",
  "method": "POST",
  "uri": "https://username:***@example.com/not/a/registry",
  "headers": {
    "head": [
      "ers"
    ]
  },
  "statusCode": "420",
  "body": {
    "response": "body"
  }
}"#
  unless thrown.output true false == expected do throw (IO.userError "buffered audit fields")
  let text : Message := {err with details := some {details with body := .str "body error text"}}
  unless text.output false false == "body error text" do throw (IO.userError "plain audit output")
  IO.println "Optional audit, required audit and buffered endpoint diagnostics passed."

end Tests.AuditDiagnostic
