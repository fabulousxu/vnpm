import Vnpm.Api.PackInput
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

def project (n : Graph.Node) : Json :=
  let fields := n.pkg.fields.filter fun (key,_) =>
    ["name","version","bin","dependencies","_id","resolved","_resolved","_from"].contains key
  .arr [.str n.location,.str n.name,.str n.path,.str n.realpath,.str n.pkgid,.bool n.isTop,.obj fields]

def actual (_ : String) (tree : Graph.Tree) : Result :=
  .ok (.arr (tree.all.map project))

end Vnpm.Api.ExecMatch
