import Lean.Data.Json
import Vnpm.CLI.AuditReport

namespace Tests.AuditReport

open Vnpm Audit

def finding (d : Json) : Option Finding := do
  let severity ← Severity.parse (d.text "severity")
  let fix := match d.get "fixAvailable" with
    | .bool true => Fix.normal
    | .bool false => Fix.never
    | obj => Fix.force (obj.text "name") (obj.text "version") (obj.get "isSemVerMajor" == .bool true)
  return { name := d.text "name", severity, direct := d.get "isDirect" == .bool true
           via := (d.get "via").items, effects := (d.get "effects").items.filterMap Json.string?
           range := d.text "range", nodes := (d.get "nodes").items.filterMap Json.string?
           fix, blocked := d.get? "fixBlockedByReleaseAge" }

def flags (v : Json) : Graph.Flags :=
  { dev := v.get "dev" == .bool true, optional := v.get "optional" == .bool true
    peer := v.get "peer" == .bool true, devOptional := v.get "devOptional" == .bool true }

def probe (text : String) : Lean.Json := Id.run do
  let .ok d := Json.parse text | return .null
  let some items := (d.get "findings").items.mapM finding | return .null
  let report : Report := ⟨Report.ordered items,(d.get "flags").items.map flags⟩
  let codes := ("" :: (Severity.all.map Severity.text ++ ["none"])).map fun s =>
    (report.exitCode s).toNat
  let showOne := fun color key =>
    match CLI.AuditReport.render color report key with
    | .error e => Lean.Json.arr #[.str e]
    | .ok s => Lean.Json.str s
  let rendered := [false,true].flatMap fun c => ["detail","install","json","quiet"].map (showOne c)
  return .arr #[Lean.toJson codes,.arr rendered.toArray]

def run : IO Unit := do
  let counts := dependencies [{},{dev := true,peer := true},{optional := true,peer := true}]
  unless counts == .obj [("prod",.num 1),("dev",.num 1),("optional",.num 1),("peer",.num 2),
                          ("peerOptional",.num 0),("total",.num 2)] do throw (IO.userError "audit flags")
  let affected : Finding := {
    name := "x",severity := .moderate,range := "<2",
    via := [.obj [("title",.str "example"),("url",.str "https://example.invalid")]],effects := ["y"]}
  let dep : Finding := {
    name := "y",severity := .moderate,range := "*",via := [.str "x"],
    effects := ["x"],fix := .force "y" "2.0.0" true}
  let report : Report := {findings := [affected,dep]}
  unless report.exitCode "" == 1 && report.exitCode "moderate" == 1 && report.exitCode "high" == 0 &&
      report.exitCode "none" == 0 && report.count .moderate == 2 do throw (IO.userError "audit exit")
  let .ok rendered := CLI.AuditReport.detail false report | throw (IO.userError "audit report")
  unless (rendered.splitOn "x  <2").length == 2 && rendered.contains "  y  *\n" &&
      rendered.contains "including breaking changes" do throw (IO.userError "cyclic audit")
  let .error _ := CLI.AuditReport.install false {findings := [{affected with severity := .info}]} |
    throw (IO.userError "upstream info-only summary")
  IO.println "Audit thresholds, dependency counts, effect cycles and summary diagnostics passed."

end Tests.AuditReport
