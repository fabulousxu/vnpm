import Vnpm.Api.PackInput
import Vnpm.Api.ArbDecision
import Vnpm.Exec.Cache

namespace Vnpm.Api.ExecMatch

open Exec Package

def parse : Json → Except Error Spec.Result
  | .arr [.str cwd,.str home,.str base,.str raw] => PackInput.parse ⟨cwd,home,base,none,raw⟩
  | _ => .error invalid

def describe (s : Spec.Result) : Json :=
  let canonical := if s.type == "directory" then s.fetch?.getD s.request.raw else s.request.raw
  .arr [.str s.request.raw,(s.request.name.map Json.str).getD .null,.str s.request.rawSpec,
    .str s.type,.str canonical,.bool s.registry,.bool (selectByName s false),.bool (selectByName s true)]

def entry : Json → Except Error PackageView
  | .arr [.str name,.str version,.str pid,.bool top,.str resolved,.str realpath] =>
    .ok ⟨name,version,pid,top,resolved,realpath⟩
  | _ => .error invalid

def eligible (s : Spec.Result) (cache shallow : Bool) (pkg : Json) (v : PackageView) : Bool :=
  byName s cache shallow v || bySource s cache pkg v

def first (s : Spec.Result) (cache shallow : Bool) (pkg : Json) (vs : List PackageView) :=
  vs.findIdx? (eligible s cache shallow pkg)

def choose : Json → Result
  | .arr [input,.bool cache,.bool shallow,pkg,.arr rows] => do
    let s ← parse input
    let vs ← rows.mapM entry
    let i := first s cache shallow pkg vs
    return (i.map fun n => Json.num n).getD .null
  | _ => .error invalid

/-- The inventory owns the name index. Remaining observations must be
    lazy: a satisfied candidate closes its iterator before any later
    getters, and a shallow lookup checks depth before reading a package. -/
inductive Test where
  | top | exact | version | resolved | realpath
  deriving Repr, DecidableEq

def Test.key : Test → String
  | .top => "top"
  | .exact => "exact"
  | .version => "version"
  | .resolved => "resolved"
  | .realpath => "realpath"

abbrev Rule := ArbDecision.Tree Test Bool

def byNameRule (s : Spec.Result) (cache shallow : Bool) : Rule :=
  let version : Rule := if cache then .leaf false else .ask .version (.leaf true) (.leaf false)
  let exact : Rule := if s.type == "version" then .ask .exact (.leaf true) version else version
  let test : Rule := if s.request.rawSpec == "*" then .leaf true else exact
  if shallow then .ask .top test (.leaf false) else test

def bySourceRule : Rule :=
  .ask .resolved (.leaf true) (.ask .realpath (.leaf true) (.leaf false))

inductive Query where
  | named | source | fresh
  deriving Repr, DecidableEq

def query (s : Spec.Result) (cache : Bool) : Query :=
  if selectByName s cache then .named
  else if !cache && s.type == "directory" then .fresh else .source

def rule (s : Spec.Result) (cache shallow : Bool) : Rule :=
  match query s cache with
  | .named => byNameRule s cache shallow
  | .source => bySourceRule
  | .fresh => .leaf false

def Query.key : Query → String
  | .named => "name"
  | .source => "source"
  | .fresh => "fresh"

def plan (s : Spec.Result) (cache shallow : Bool) : Json :=
  .arr [.str (query s cache).key,(rule s cache shallow).encode Test.key Json.bool]

def scan : Json → Result
  | .arr [input,.bool cache,.bool shallow] => do
    return plan (← parse input) cache shallow
  | _ => .error invalid

def sameSource (actual expected : String) : Bool :=
  !expected.isEmpty && actual == expected

def accepts (version range : String) : Bool :=
  (SemVer.Range.parse range).any (·.satisfies version)

def test : Json → Result
  | .arr [.str "version",.str actual,.str range] => .ok (.bool (accepts actual range))
  | .arr [.str "source",.str actual,.str expected] => .ok (.bool (sameSource actual expected))
  | _ => .error invalid

/-- Interpretation of observations against the CLI's immutable tree.
    The workspace observes one getter at a time instead. -/
def observe (s : Spec.Result) (pkg : Json) (p : PackageView) : Test → Bool
  | .top => p.top
  | .exact => p.pid == s.request.raw
  | .version => accepts p.version s.request.rawSpec
  | .resolved => sameSource p.resolved (pkg.text "_resolved")
  | .realpath => sameSource p.realpath (pkg.text "_resolved")

def project (n : Graph.Node) : Json :=
  let fields := n.pkg.fields.filter fun (key,_) =>
    ["name","version","bin","dependencies","_id","resolved","_resolved","_from"].contains key
  .arr [.str n.location,.str n.name,.str n.path,.str n.realpath,.str n.pkgid,.bool n.isTop,.obj fields]

def actual (_ : String) (tree : Graph.Tree) : Result :=
  .ok (.arr (tree.all.map project))

end Vnpm.Api.ExecMatch
