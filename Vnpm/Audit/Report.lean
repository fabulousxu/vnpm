import Vnpm.Graph.Tree
import Vnpm.Data.Collate

namespace Vnpm.Audit

inductive Severity where
  | info | low | moderate | high | critical
  deriving BEq, Repr, DecidableEq, Inhabited

namespace Severity

def all := [info,low,moderate,high,critical]

def text : Severity → String
  | .info => "info"
  | .low => "low"
  | .moderate => "moderate"
  | .high => "high"
  | .critical => "critical"

def rank : Severity → Nat
  | .info => 0
  | .low => 1
  | .moderate => 2
  | .high => 3
  | .critical => 4

def parse (s : String) := all.find? (·.text == s)

def threshold (s : String) :=
  if s.isEmpty then low.rank else ((parse s).map rank).getD 5

def highest (a b : Severity) := if a.rank < b.rank then b else a

end Severity

inductive Fix where
  | normal
  | never
  | force (name version : String) (major : Option Bool)
  deriving Repr, BEq, Inhabited

def Fix.json : Fix → Json
  | .normal => .bool true
  | .never => .bool false
  | .force name version breaking => .obj ([("name",.str name),("version",.str version)] ++
      breaking.toList.map fun b => ("isSemVerMajor",.bool b))

structure Finding where
  name : String
  severity : Severity
  direct : Bool := false
  via : List Json := []
  effects : List String := []
  range : String := ""
  nodes : List String := []
  fix : Fix := .normal
  blocked : Option Json := none
  deriving Repr, Inhabited

def Finding.json (v : Finding) : Json :=
  .obj ([("name",.str v.name),("severity",.str v.severity.text),("isDirect",.bool v.direct),
    ("via",.arr v.via),("effects",.arr (v.effects.map Json.str)),("range",.str v.range),
    ("nodes",.arr (v.nodes.map Json.str)),("fixAvailable",v.fix.json)] ++
    v.blocked.toList.map ("fixBlockedByReleaseAge",·))

/-- Arborist counts the root in prod and permits overlapping dev, peer
    and optional flags. Only the total excludes the root. A peerOptional
    edge contributes through both flags, not a separate node flag. -/
def dependencies (flags : List Graph.Flags) : Json :=
  let prod := flags.countP fun f => !(f.dev || f.optional || f.peer)
  .obj [("prod",.num prod),("dev",.num (flags.countP (·.dev))),
    ("optional",.num (flags.countP (·.optional))),("peer",.num (flags.countP (·.peer))),
    ("peerOptional",.num 0),("total",.num (.fromInt (Int.ofNat flags.length - 1)))]

structure Report where
  findings : List Finding := []
  flags : List Graph.Flags := []
  deriving Repr, Inhabited

namespace Report

/-- Object enumeration moves canonical array indices before the remaining
    locale-ordered names, even for the text reporter. -/
def ordered (items : List Finding) : List Finding :=
  let (numeric,other) := items.partition (Json.index? ·.name |>.isSome)
  numeric.mergeSort (fun x y => (Json.index? x.name).getD 0 ≤ (Json.index? y.name).getD 0) ++
    Collate.sortBy other (·.name)

def fromTree (tree : Graph.Tree) (items : List Finding) : Report :=
  ⟨ordered items,tree.order.map tree.flagsAt⟩

def count (r : Report) (s : Severity) : Nat := r.findings.countP (·.severity == s)

def counts (r : Report) : Json :=
  .obj (Severity.all.map (fun s => (s.text,.num (r.count s))) ++ [("total",.num r.findings.length)])

def metadata (r : Report) : Json :=
  .obj [("vulnerabilities",r.counts),("dependencies",dependencies r.flags)]

def json (r : Report) : Json :=
  .obj [("auditReportVersion",.num 2),
    ("vulnerabilities",Json.object (r.findings.map fun v => (v.name,v.json))),
    ("metadata",r.metadata)]

def fails (r : Report) (level : String) : Bool :=
  r.findings.any fun item => Severity.threshold level ≤ item.severity.rank

def exitCode (r : Report) (level : String) : UInt32 := if r.fails level then 1 else 0

end Report
end Vnpm.Audit
