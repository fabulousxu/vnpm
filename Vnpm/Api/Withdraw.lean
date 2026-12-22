import Vnpm.Api.Request
import Vnpm.Registry.Unpublish

namespace Vnpm.Api.Withdraw

open Package Registry.Unpublish

structure Target where
  name : String
  version : Option String
  spec : String
  deriving Repr, BEq

def Target.path (t : Target) := "/" ++ t.name.replace "/" "%2f"

def reject (message : String) : Error := {code := "EUNPUBLISH",message}

def target (spec : Spec.Result) : Except Error Target := do
  let .registry _ := spec.source | throw (reject rangeError)
  let some name := spec.request.name | throw (reject rangeError)
  if !(name.splitOn "/").all (fun x => !["",".",".."].contains x) then throw (reject rangeError)
  let v := spec.request.rawSpec
  if v == "*" || v.isEmpty then return ⟨name,none,spec.format⟩
  if spec.type != "version" then throw (reject rangeError)
  return ⟨name,some v,spec.format⟩

def parse (input : Json) : Except Error Target := do
  let source ← match input with
    | .str raw => pure (Spec.parse ⟨"/","/"⟩ raw)
    | .arr [.str name,.str raw] => pure (Spec.resolve ⟨"/","/"⟩ name raw)
    | _ => throw invalid
  target (← source.mapError fun e => {message := e.message,code := e.code})

def start (input : Json) : Result := do
  let t ← parse input
  return .arr [.str t.path,.str t.spec]

/-- The library explicitly accepts whole-package and last-version
    requests. The CLI applies its own force check before any such action.
    For an abbreviated document with no version map, require separate
    evidence for the exact requested release. -/
def single (name version : String) (pkg : Json) : Bool :=
  let tags := pkg.get "dist-tags"
  (pkg.get "name").string? == some name && (pkg.get "version").string? == some version &&
    (tags.get "latest").string? == some version && tags.fields.all (fun p => p.2.string? == some version) &&
    match pkg.get? "time" with
    | none => true
    | some (.obj times) => times.all (fun p => [version,"created","modified"].contains p.1)
    | _ => false

def available (pkg : Json) : Except Error Json.Fields :=
  match pkg.get? "versions" with
  | none => .ok []
  | some (.obj xs) => .ok xs
  | _ => .error (reject changed)

def action (t : Target) (pkg : Json) (dry : Bool) : Except Error Action := do
  if dry then return .skip
  let some v := t.version | return .removeAll
  let versions ← available pkg
  if versions.isEmpty then
    if single t.name v pkg then return .removeAll
    throw (reject (noVersions t.name v))
  if !Update.truthy ((pkg.get "versions").get v) then return .skip
  if versions.length == 1 then return .removeAll
  return .revise v

inductive Mutation where
  | skip
  | whole (rev : String)
  | update (rev : String) (body : Json) (file : String)
  deriving Repr

def commit (t : Target) (base : String) (pkg : Json) : Action → Except Error Mutation
  | .skip => .ok .skip
  | .removeAll => do return .whole (← (revision t.name pkg).mapError reject)
  | .revise v => do
    let rev ← (revision t.name pkg).mapError reject
    let doc ← (rewrite pkg v).mapError (fun message => Request.typeError message)
    let file ← (tarball base t.name v pkg).mapError reject
    return .update rev doc file

def prepare (t : Target) (base : String) (pkg : Json) (dry : Bool) : Except Error Mutation := do
  commit t base pkg (← action t pkg dry)

def wire (t : Target) : Mutation → Json
  | .skip => .arr [.str "skip"]
  | .whole rev => .arr [.str "DELETE",.str (suffix t.path rev)]
  | .update rev body file => .arr [.str "PUT",.str (suffix t.path rev),body,.str file]

def plan : Json → Result
  | .arr [raw,.str base,.obj pkg,.bool dry] => do
    let t ← parse raw
    return wire t (← prepare t base (.obj pkg) dry)
  | _ => .error invalid

/-- The final DELETE cannot inherit its authority from a URL in a
    registry response. Revalidate the path and the intervening read. -/
def finish (t : Target) (file : String) (pkg : Json) : Except Error String := do
  let some v := t.version | throw (reject changed)
  if !(conventional t.name v).contains file then throw (reject unsafeTarball)
  let rev ← (confirmation t.name v pkg).mapError reject
  return suffix ("/" ++ file) rev

def remove : Json → Result
  | .arr [raw,.str file,.obj pkg] => do
    return .str (← finish (← parse raw) file (.obj pkg))
  | _ => .error invalid

end Vnpm.Api.Withdraw
