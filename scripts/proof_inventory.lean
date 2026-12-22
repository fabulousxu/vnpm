import Lean
import Vnpm

/- Used by check_proofs.py. The driver appends the actual entry point
   definitions in separate namespaces so all entry points can be inspected together. -/
namespace Inventory
open Lean Elab Command

private def owner? (env : Environment) (name : Name) : Option Name := do
  let idx ← env.getModuleIdxFor? name
  let modName := env.header.moduleNames[idx.toNat]!
  guard ((`Vnpm).isPrefixOf modName)
  return modName

private def kind (env : Environment) (info : ConstantInfo) : String :=
  if isExtern env info.name then "extern"
  else match info with
    | .thmInfo _ => "theorem"
    | .defnInfo _ => "definition"
    | .opaqueInfo _ => "opaque"
    | .ctorInfo _ => "constructor"
    | .inductInfo _ => "inductive"
    | .recInfo _ => "recursor"
    | .axiomInfo _ => "axiom"
    | .quotInfo _ => "quotient"

private def uses (env : Environment) (e : Expr) : Array String :=
  (e.getUsedConstants.filter fun n => (owner? env n).isSome).map toString

def dump (roots : Array Name) : CommandElabM Unit := do
  let env ← getEnv
  let some dest ← IO.getEnv "VNPM_PROOF_INDEX" | throwError "Missing proof output path"
  let out ← IO.FS.Handle.mk dest .write
  let allowed := [``propext, ``Classical.choice, ``Quot.sound]
  let modules := env.header.moduleNames.filter ((`Vnpm).isPrefixOf ·)
  out.putStrLn (toJson (modules.map toString)).compress
  for root in roots do
    let info ← getConstInfo root
    let some value := info.value? | throwError "No definition for entry point {root}"
    out.putStrLn (toJson (toString root, uses env value)).compress
  for (name, info) in env.constants do
    let some owner := owner? env name | continue
    if info.isAxiom then throwError "Unexpected project axiom {name}"
    let dependencies ← collectAxioms name
    for dep in dependencies do
      unless allowed.contains dep do
        throwError "{name} depends on unexpected axiom {dep}"
    let line := ((← findDeclarationRanges? name).map (·.selectionRange.pos.line)).getD 0
    let calls := info.value?.map (uses env) |>.getD #[]
    let obj := Json.arr #[toJson name.toString, toJson (privateToUserName name).toString,
      toJson owner.toString, toJson line, toJson (kind env info),
      toJson (uses env info.type), toJson calls, toJson (dependencies.map toString),
      toJson info.isUnsafe, toJson info.isPartial, toJson (env.isProjectionFn name)]
    out.putStrLn obj.compress
  out.flush

end Inventory
