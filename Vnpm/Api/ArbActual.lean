import Vnpm.Api.ArbDecision
import Vnpm.Api.ArbActualPaths
import Vnpm.Graph.Actual

namespace Vnpm.Api.ArbActual
open ArbDecision

inductive Step where
  | scan | map | targets | synthesize | moduleExt | packageExt
  | find | parent | transplant | dependencies
  deriving DecidableEq, Repr

def Step.name : Step → String
  | .scan => "scan"
  | .map => "map"
  | .targets => "targets"
  | .synthesize => "synthesize"
  | .moduleExt => "module"
  | .packageExt => "package"
  | .find => "find"
  | .parent => "parent"
  | .transplant => "transplant"
  | .dependencies => "dependencies"

/-- The hidden lock is a complete virtual tree. Reusing it only requires
    workspace repair and optional transplantation. A full scan reconstructs
    both extension passes before looking for missing dependencies. -/
def steps (global ignoreMissing cached : Bool) : List Step :=
  if cached then [.map,.synthesize,.transplant] else
  [.scan,.map,.targets,.synthesize,.moduleExt,.packageExt] ++
    (if ignoreMissing then [] else [.find]) ++ [.parent,.transplant] ++
    (if global then [.dependencies] else [])

def hidden := anyOf [["local","allowed"]]
def reuse := anyOf [["cached","concrete"]]
def store := anyOf [["other","underStore"]]
def visit := anyOf [["ordinary","unseen"]]
def resolved := anyOf [["exists","concrete","direct"]]
def orphan := anyOf [["found","top","unattached"]]
def inherit := anyOf [["workspace","overrides"]]
def link := anyOf [["linked","mapped"]]
def synthesize := anyOf [["undeclared","missing"]]
def install := anyOf [["ordinary","dependency","named","installed"]]
def mirror := anyOf [["link","provenance"]]
def reapply := anyOf [["link","overrides"]]
def transplant := anyOf [["provided","different"]]

def kind (b : Tree String Bool) := b.encode id Json.bool

def rules : Json := .obj [
  ("hidden",kind hidden), ("reuse",kind reuse), ("store",kind store), ("visit",kind visit),
  ("resolved",kind resolved), ("orphan",kind orphan), ("inherit",kind inherit),
  ("link",kind link), ("synthesize",kind synthesize), ("install",kind install),
  ("mirror",kind mirror), ("reapply",kind reapply), ("transplant",kind transplant),
  ("fields",.arr [.str "dependencies",.str "devDependencies",.str "optionalDependencies",.str "peerDependencies"]),
  ("strategy",.str "linked"), ("storeDir",.str ".store"), ("default",.str "*"), ("file",.str "file:")]

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "steps",.bool global,.bool ignoreMissing,.bool cached] =>
    if global && cached then .error invalid else
      .ok (.arr ((steps global ignoreMissing cached).map (fun s => .str s.name)))
  | _ => .error invalid

end Vnpm.Api.ArbActual
