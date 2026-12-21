import Vnpm.Runtime.TreeScripts
import Vnpm.Lifecycle.LinkedBuild
import Vnpm.Lifecycle.Reify
import Vnpm.Proofs.ArboristSwitches
import Vnpm.Proofs.Process

namespace Vnpm.Runtime.TreeScripts

open Lifecycle Config BuildScripts

theorem owner_gate (ctx : Context) (o : Arborist.Options) (global : Bool) :
    LinkedBuild.includeRoot (({} : Lifecycle.Reify.Access).build
      (Arborist.Plan.loaded ctx o).config) global = true ↔
      global = false ∧ o.arb.get "dangerouslyAllowAllScripts" = .bool true ∧
        o.flag "ignoreScripts" = false := by
  simp [LinkedBuild.includeRoot, Lifecycle.Reify.Access.build, Build.settings,
    Arborist.Plan.explicit_bypass, Arborist.Plan.skip_scripts, and_assoc]

theorem direct (loaded : Loaded) (notify : String → IO Unit) (bin cmd : String) (p : Platform) :
    (Script.Caller.direct notify).environment loaded bin cmd p = loaded.ctx.env := by
  rfl

theorem not_path (s : String) (length : s.toList.length ≠ 4) : s.toLower ≠ "path" := by
  intro eq
  have h := congrArg (fun v => v.toList.length) eq
  simp only [String.toLower, String.toList_map, List.length_map] at h
  exact length h

theorem event (i : Invocation) (root : String) (base : Environment) :
    (i.env root base).lookup "npm_lifecycle_event" = some i.event ∧
    (i.env root base).lookup "npm_lifecycle_script" = some i.script ∧
    (i.env root base).lookup "npm_package_json" = some (Path.absolute i.dir "package.json") := by
  have a : "npm_lifecycle_event".toLower ≠ "path" := not_path _ (by decide)
  have b : "npm_lifecycle_script".toLower ≠ "path" := not_path _ (by decide)
  have c : "npm_package_json".toLower ≠ "path" := not_path _ (by decide)
  simp [Invocation.env, Invocation.withPaths, prependPath, Environment.overlay, Environment.set, List.lookup, a, b, c]

theorem link_location (h : Build.Hook) (notRoot : h.item.node.isRoot = false)
    (link : h.item.node.isLink = true) : location h = h.item.target.location := by
  simp [location, notRoot, link]

theorem physical_location (h : Build.Hook) (notRoot : h.item.node.isRoot = false)
    (physical : h.item.node.isLink = false) : location h = h.item.node.location := by
  simp [location, notRoot, physical]

theorem result_iff (cfg : Layers) (r : Execution) :
    r.result cfg = none ↔ r.failure = none := by
  simp [Execution.result]

theorem succeeded (cfg : Layers) (i : Invocation) (r : Posix.Output) :
    (captured cfg i r).result cfg = none ↔ r.status = .exited 0 := by
  rw [result_iff]
  cases r with
  | mk status out err =>
    cases status with
    | exited code => cases code <;> simp [captured]
    | signaled n => simp [captured]
    | failed n =>
      simp only [captured, Id.run, pure, Pure.pure]
      split <;> simp_all [internal]

theorem exit_code (cfg : Layers) (i : Invocation) (code : Nat) (bound : code < 256)
    (out err : ByteArray) :
    outcome (captured cfg i ⟨Process.decode code,out,err⟩) = some (.num code,.null) := by
  rw [Process.exited code bound]
  cases code with
  | zero => rfl
  | succ n =>
    change some (Json.num (n.succ.toUInt32.toNat), Json.null) = _
    rw [Nat.toUInt32, UInt32.toNat_ofNat', Nat.mod_eq_of_lt (by omega)]

theorem signal (cfg : Layers) (i : Invocation) (number : Nat) (bound : number < 128)
    (out err : ByteArray) :
    outcome (captured cfg i ⟨Process.decode (256 + number),out,err⟩) =
      some (.null,.str (Process.signalName number)) := by
  rw [Process.signaled number (by omega)]
  rfl

theorem missing (cfg : Layers) (i : Invocation) (out err : ByteArray) :
    outcome (captured cfg i ⟨Process.decode (512 + 2),out,err⟩) =
      some (.str "ENOENT",.null) := by
  rw [Process.failed 2]
  rfl

end Vnpm.Runtime.TreeScripts
