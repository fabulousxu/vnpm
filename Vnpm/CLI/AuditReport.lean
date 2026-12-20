import Vnpm.Audit.Report
import Vnpm.Data.Inspect
import Vnpm.CLI.Branch
import Std.Data.HashSet

namespace Vnpm.CLI.AuditReport

open Vnpm.Audit

def bold (c : Bool) := paint c "1" "22"

def strong (c : Bool) (tone value : String) := paint c tone "39" (bold c value)

def label (c : Bool) (s : Severity) : String :=
  match s with
  | .moderate => strong c "33" s.text
  | .high => strong c "31" s.text
  | .critical => strong c "35" s.text
  | _ => bold c s.text

def summary (c : Bool) (report : Report) : Except String String := do
  let total := report.findings.length
  if total == 0 then return "found " ++ strong c "32" "0" ++ " vulnerabilities"
  let levels := (Severity.all.drop 1).filter (report.count · > 0)
  let some first := levels.head?
    | throw "undefined is not iterable (cannot read property Symbol(Symbol.iterator))"
  let count := report.count first
  let detail := fun s => toString (report.count s) ++ " " ++ label c s
  let headline := if levels.length > 1 then
      strong c "31" (toString total) ++ " vulnerabilities (" ++
        String.intercalate ", " (levels.map detail) ++ ")"
    else detail first ++ " severity vulnerabilit" ++ if count == 1 then "y" else "ies"
  let fixes := report.findings.map (·.fix)
  let forced := fixes.filterMap fun f => match f with
    | .force _ _ breaking => some (breaking.getD false)
    | _ => none
  let never := fixes.contains .never
  let mut lines := #[headline]
  if fixes.contains .normal then
    let which := if !forced.isEmpty || never then "issues that do not require attention" else "all issues"
    lines := lines.push ("To address " ++ which ++ ", run:\n  npm audit fix")
  if !forced.isEmpty then
    let suffix := if forced.contains true then " (including breaking changes)" else ""
    lines := lines.push ("To address all issues" ++ (if never then " possible" else "") ++
      suffix ++ ", run:\n  npm audit fix --force")
  if never then
    lines := lines.push "Some issues need review, and may require choosing\na different dependency."
  return String.intercalate "\n\n" lines.toList

def install (c : Bool) (report : Report) : Except String String := do
  let text ← summary c report
  return text ++ if report.findings.isEmpty then "" else "\n\nRun `npm audit` for details."

def advice (c : Bool) : Fix → List String
  | .never => [strong c "31" "No fix available"]
  | .normal => [strong c "32" "fix available" ++ " via `npm audit fix`"]
  | .force name version breaking =>
    [strong c "33" "fix available" ++ " via `npm audit fix --force`",
      "Will install " ++ name ++ "@" ++ version ++ ", which is " ++
        if breaking.getD false then "a breaking change" else "outside the stated dependency range"]

def property (doc : Json) (key : String) := ((doc.get? key).map Inspect.asString).getD "undefined"

def lines (c top : Bool) (v : Finding) : List String := Id.run do
  let mut out := #[bold c v.name ++ "  " ++ v.range]
  if top && v.severity != .low then out := out.push ("Severity: " ++ label c v.severity)
  for via in v.via do
    match via with
    | .str name => out := out.push ("Depends on vulnerable versions of " ++ bold c name)
    | d =>
      if top then out := out.push (bold c (property d "title") ++ " - " ++ property d "url")
  return out.toList ++ (if top then advice c v.fix else []) ++ v.nodes.map (paint c "2" "22")

private structure Printed where
  visited : Std.HashSet String := {}
  text : Array String := #[]

/-- The visited set is shared across roots. Each expansion consumes a
    previously unseen package, including cycles through indirect findings. -/
private def visit (c : Bool) (table : Std.HashMap String Finding) (pad : String)
    (out : Printed) (v : Finding) : Nat → Printed
  | 0 => out
  | fuel+1 => Id.run do
    if out.visited.contains v.name then return out
    let mut out := {out with visited := out.visited.insert v.name}
    for line in lines c pad.isEmpty v do
      out := {out with text := out.text.push (pad ++ line)}
    for effect in v.effects do
      if let some child := table[effect]? then
        out := visit c table (pad ++ "  ") out child fuel
    return out

def detail (c : Bool) (report : Report) : Except String String := do
  let tail ← summary c report
  if report.findings.isEmpty then return tail
  let table := Std.HashMap.ofList (report.findings.map fun v => (v.name,v))
  let mut out : Printed := {text := #[bold c "# npm audit report",""]}
  for v in report.findings do
    if v.via.any (·.string?.isNone) then
      out := visit c table "" out v report.findings.length
      out := {out with text := out.text.push ""}
  return String.intercalate "\n" (out.text.push tail).toList

def render (c : Bool) (report : Report) : String → Except String String
  | "quiet" => .ok ""
  | "json" => .ok (report.json.render "  ")
  | "detail" => detail c report
  | _ => install c report

end Vnpm.CLI.AuditReport
