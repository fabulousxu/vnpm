import Vnpm.Audit.Analysis
import Vnpm.Install.QuickAudit
import Vnpm.Resolver.Requests
import Vnpm.Graph.Bundle

namespace Vnpm.Audit.Repair

open Graph Config Resolver

def controlled (cfg : Layers) := cfg.read .cli "force" == some (.flag true)

def owned (t : Tree) (loc name : String) : Bool :=
  (t.node? loc).any (fun n => n.isRoot || n.workspace) &&
    (t.edgesOut loc).any (fun edge => edge.name == name && edge.kind != .workspace)

def provided (e : Evidence) (name version : String) :=
  let manifest := (e.pack.get "versions").get version
  e.name == name && Package.Name.validOld name && (SemVer.parse version).isSome &&
    manifest.text "name" == name && manifest.text "version" == version

def replacement (t : Tree) (e : Evidence) (loc : String) : Except String (Option Replacement) :=
  match e.fix with
  | .normal | .never => .ok none
  | .force name version _ =>
    if owned t loc name && provided e name version then .ok (some ⟨loc,name,version⟩)
    else .error "Refusing a replacement without a matching project dependency and registry version"

def age (e : Evidence) (block : Json) :=
  let cutoff := ((block.text "before").take 10).toString
  let v := block.text "version"
  s!"A fix for {e.name} is available ({e.name}@{v}) but was published after the configured release-age " ++
    s!"cutoff ({cutoff}), so {e.name} was left at a vulnerable version.\n" ++
    s!"To install it, add \"{e.name}\" to min-release-age-exclude, or relax min-release-age or before."

def bundled (n owner : Node) :=
  s!"{n.location}\nis a bundled dependency of\n{owner.name}@{owner.version} at {owner.location}\n" ++
    "It cannot be fixed automatically.\n" ++ s!"Check for updates to the {owner.name} package."

def manual (e : Evidence) (loc : String) :=
  s!"Manual fix required in linked project at ./{loc} for {e.name}@{Ranges.simplify e.versions e.range}.\n" ++
    s!"'cd ./{loc}' and run 'npm audit' for details."

def suggestions (e : Evidence) :=
  match e.fix with
  | .never => "No fix available for " ++ e.name ++ "@" ++ Ranges.simplify e.versions e.range
  | .force name version major =>
    s!"Updating {name} to {version}, which is " ++
      if major.getD false then "a SemVer major change." else "outside your stated dependency range."
  | .normal => ""

structure Plan where
  edits : List Replacement := []
  messages : String := ""
  avoid : Map String := {}

def ranges (s : Analysis) (force : Bool) : Map String :=
  s.entries.map fun _ e =>
    if force && !e.tops.isEmpty then Ranges.simplify e.versions e.range else e.range

def notices (cfg : Layers) (tree : Tree) (s : Analysis) : String := Id.run do
  let warn := Install.Command.warning cfg
  let mut messages := ""
  for e in s.items do
    if let some b := e.blocked then messages := messages ++ warn "audit" (age e b)
    for n in e.nodes.reverse do
      let some owner := (Bundle.bundler tree n.location).bind tree.node? | continue
      messages := messages ++ warn ("audit fix " ++ n.name ++ "@" ++ n.version) (bundled n owner)
  return messages

def initial (cfg : Layers) (tree : Tree) (s : Analysis) : Plan :=
  {messages := notices cfg tree s,avoid := ranges s (controlled cfg)}

def targets (s : Analysis) := s.items.flatMap fun e => e.tops.reverse.map (e,·)

def propose (cfg : Layers) (tree : Tree) (target : Evidence × String) :
    Except String (Option Replacement × String) :=
  let (e,loc) := target
  let warning := Install.Command.warning cfg "audit"
  match tree.node? loc with
  | none => .error "Missing audit target"
  | some n =>
    if !n.isRoot && !n.workspace then .ok (none,warning (manual e loc))
    else match replacement tree e loc with
      | .error err => .error err
      | .ok edit => .ok (edit,if e.fix != Fix.normal then warning (suggestions e) else "")

def plan (cfg : Layers) (tree : Tree) (s : Analysis) : Except String Plan :=
  let base := initial cfg tree s
  if !controlled cfg then .ok base
  else match (targets s).mapM (propose cfg tree) with
    | .error e => .error e
    | .ok choices => .ok {base with edits := choices.filterMap Prod.fst
                                    messages := base.messages ++ String.join (choices.map Prod.snd)}

/-- In an Arborist dry run the original report survives, but a replaced
    node has lost its incoming edges and is detached from the tree. -/
def preview (s : Analysis) (ideal : Tree) : Report :=
  let finding := fun (e : Evidence) =>
    let live := fun (n : Node) =>
      (ideal.node? n.location).any (fun v => v.packageName == n.packageName && v.version == n.version)
    let paths := e.nodes.map fun n => if live n then n.location else ""
    {e.finding ideal with nodes := Collate.sortBy paths id
                          direct := e.nodes.any (fun n => live n && Evidence.isDirect ideal n)}
  Report.fromTree ideal (s.items.map finding)

def blocked (r : Report) := (r.findings.filter (·.blocked.isSome)).map Finding.name

def conclude (cfg : Layers) (r : Report) (result : CLI.Result) :=
  let names := blocked r
  if names.isEmpty then result else
  let text := s!"{names.length} package(s) left at a vulnerable version because " ++
    "a fix is newer than the release-age cutoff: " ++ String.intercalate ", " names ++ ".\n" ++
    "Add the package to min-release-age-exclude, or relax min-release-age or before, to install the fix."
  {result with exitCode := 1,stderr := result.stderr ++ Install.Command.warning cfg "audit" text}

end Vnpm.Audit.Repair
