import Vnpm.Audit.Advisory
import Vnpm.Registry.ReleasePolicy

namespace Vnpm.Audit.Remedy

open Registry

/-- Semver tests the declared spec with the normal stable-release policy, but
    the exclusion includes prereleases and accepts loose registry versions. -/
def safe (spec avoid : Option SemVer.Range) (v : String) : Bool :=
  Ranges.matchesVersion spec v && !Ranges.matchesVersion avoid v

def permitted (spec avoid : String) (versions : List String) :=
  versions.any (safe (SemVer.Range.parse spec) (Ranges.parse avoid))

def target (spec : String) : Option String := do
  let parsed ← (Package.Spec.parse ⟨"/","/"⟩ spec).toOption
  match parsed.source with
  | .alias req _ => return req.rawSpec
  | .registry _ => return spec
  | _ => none

def iso (ms : Int) :=
  let d := ReleaseTime.fromMillis ms
  let frac := ("00" ++ toString d.millisecond.val).takeEnd 3
  (d.toISO8601String.dropEnd 1).toString ++ "." ++ frac.toString ++ "Z"

def window (opts : Pick.Options) (pack : Json) (spec : String) : Option Json := do
  let cutoff ← opts.before
  let unbounded ← (Pick.pick pack spec {opts with before := none}).toOption
  let limited := (Pick.pick pack spec opts).toOption
  guard (limited.isNone || Pick.marked limited)
  return .obj [("version",unbounded.get "version"),("before",.str (iso cutoff))]

def alternative (opts : Pick.Options) (pack : Json) (spec : String) : Fix := Id.run do
  let .ok pkg := Pick.pick pack spec {opts with before := none, avoidStrict := true}
    | return .never
  let major := match pkg.get "_isSemVerMajor" with
    | .bool b => some b
    | _ => none
  return .force (pkg.text "name") (pkg.text "version") major

def choose (opts : Pick.Options) (pack : Json) (versions : List String)
    (raw avoid : String) : Fix × Option Json :=
  let policy := {opts with avoid,avoidStrict := false}
  match target raw with
  | none => (.never,none)
  | some spec =>
    if permitted spec avoid versions then (.normal,window policy pack spec)
    else (alternative policy pack spec,none)

/-- The setter on Arborist's Vuln objects only propagates a proposed
    replacement to a dependency if it can change that dependency's advice. -/
def replace (next current : Fix) : Bool :=
  next != current && match next, current with
    | .never, _ => true
    | _, .normal => true
    | .force .., .force _ _ (some true) => false
    | .force .., _ => true
    | _, _ => false

end Vnpm.Audit.Remedy
