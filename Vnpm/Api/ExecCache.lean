import Vnpm.Api.ExecMatch
import Vnpm.Package.Format

namespace Vnpm.Api.ExecCache

open Exec

structure Key where
  root : String
  packages : List String
  ordered : List String

def clean (value : String) : Bool :=
  !value.contains '\x00' && !value.contains '\n'

/-- Node provides the same ICU collator as the caller. Check that sorting
    has not added, removed, or rewritten a cache key component. -/
def valid (k : Key) : Bool :=
  Pack.absolute k.root && k.root != "/" && !k.packages.isEmpty && k.packages.all clean &&
    decide (k.packages.mergeSort = k.ordered.mergeSort)

def key : Json → Except Error Key
  | .arr [.str root,.arr xs,.arr ys] => do
    let some inputs := xs.mapM Json.string? | throw invalid
    let some ordered := ys.mapM Json.string? | throw invalid
    let result : Key := ⟨root,inputs,ordered⟩
    if !valid result then throw invalid
    return result
  | _ => .error invalid

def record : Json → Result
  | .arr [request,.str raw] => do
    let k ← key request
    let .ok doc := Package.decode "package.json" raw
      | throw {code := "EJSONPARSE", message := "Invalid npx cache manifest"}
    let .obj _ := doc.content | throw {code := "EINVALIDTREE", message := "Expected a cache package object"}
    let next := doc.write? (cacheRecord k.packages doc.content)
    return (next.map Json.str).getD .null
  | _ => .error invalid

def intended (s : Package.Spec.Result) (pkg : Json) : String :=
  if s.registry then
    let req := (s.registryTarget?.map Prod.fst).getD s.request
    (req.name.getD "") ++ "@" ++ pkg.text "version"
  else Pack.origin s

def validSource (need : Need) : Bool :=
  clean need.source && !need.source.isEmpty && need.source == intended need.spec need.pkg &&
    (!need.spec.registry || ((need.spec.registryTarget?.bind (·.1.name)) == (need.pkg.get "name").string? &&
      (SemVer.valid (need.pkg.text "version")).isSome))

def addition : Json → Result
  | .arr [input,pkg@(.obj _)] => do
    let entry : Need := ⟨← ExecMatch.parse input,pkg⟩
    if !validSource entry then
      throw {code := "EINVALIDTREE", message := "Mismatched npx installation source"}
    return .str entry.source
  | _ => .error invalid

def decision (add : List String) (yes : Option Bool) (tty ci : Bool) : Result :=
  match consent add yes tty ci with
  | .proceed => .ok .null
  | .cancel => .error {message := cancellation add}
  | .warn => .ok (.arr [.bool false,.str (notice add)])
  | .ask => .ok (.arr [.bool true,.str (Exec.prompt add)])

def confirm : Json → Result
  | .arr [.arr xs,raw,.bool tty,.bool ci] => do
    let some add := xs.mapM Json.string? | throw invalid
    let yes ← match raw with
      | .null => pure none
      | .bool b => pure (some b)
      | _ => throw invalid
    decision add yes tty ci
  | _ => .error invalid

def reply : Json → Result
  | .str value => if accepted value then .ok .null else .error {message := "canceled"}
  | _ => .error invalid

end Vnpm.Api.ExecCache
