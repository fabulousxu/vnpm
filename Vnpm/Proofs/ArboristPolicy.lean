import Vnpm.Proofs.ArboristSwitches
import Vnpm.Proofs.Build
import Vnpm.Runtime.BuildScripts
import Vnpm.Lifecycle.Reify

namespace Vnpm.Arborist.Plan

open Lifecycle Lifecycle.Build

theorem strict (ctx : Config.Context) (o : Options) :
    (loaded ctx o).config.flag "strict-allow-scripts" = o.flag "strictAllowScripts" := by
  change (some (Config.Value.flag (o.flag "strictAllowScripts")) == some (.flag true)) = _
  cases o.flag "strictAllowScripts" <;> rfl

theorem needs_review (ctx : Config.Context) (o : Options) :
    Reify.strict (loaded ctx o).config = true ↔ o.flag "strictAllowScripts" = true ∧
      o.flag "ignoreScripts" = false ∧ o.arb.get "dangerouslyAllowAllScripts" ≠ .bool true := by
  have noCache : (loaded ctx o).config.flatStrictScripts = false := rfl
  simp [Reify.strict, Config.Layers.strictScriptReview, strict, noCache, package_scripts,
    ← Bool.not_eq_true, explicit_bypass, and_assoc]

theorem no_implicit_grant (s : ScriptIdentity.Subject) :
    AllowScripts.verdict s [] = none := by
  simp [AllowScripts.verdict]

theorem direct_scripts {ctx : Config.Context} {o : Options} {xs : List Item}
    {links : Bool} {h : Hook} {payload : List String}
    (scheduled : h ∈ (batch (({} : Reify.Access).build (loaded ctx o).config payload) xs links).hooks)
    (dependency : h.item.node.workspace = false) :
    o.flag "ignoreScripts" = false ∧ o.arb.get "dangerouslyAllowAllScripts" = .bool true := by
  have ready := (permitted scheduled).2.1
  simp [runnable, allowed, dependency, Reify.Access.build, settings, no_implicit_grant,
    package_scripts, explicit_bypass] at ready
  exact ⟨ready.1.1,ready.2⟩

theorem direct_denial (cfg : Config.Layers) (o : Build.Settings) (xs : List Item) (links : Bool) :
    (CLI.BuildLog.late cfg o xs links).isSome = true ↔
      ∃ x ∈ xs, unreviewed o links x = true := by
  unfold CLI.BuildLog.late
  simp only [Id.run, pure, Pure.pure]
  split
  · next h =>
    rw [List.isEmpty_iff, List.filter_eq_nil_iff] at h
    simpa using h
  · next h =>
    rw [List.isEmpty_iff, List.filter_eq_nil_iff] at h
    simpa using h

end Vnpm.Arborist.Plan
