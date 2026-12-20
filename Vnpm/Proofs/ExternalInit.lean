import Vnpm.Proofs.Create
import Vnpm.Proofs.ScriptReify
import Vnpm.Package.Init.External

namespace Vnpm.Package.Init.External

open Config

theorem argv {ctx : Spec.Context} {cfg : Layers} {name : String} {rest : List String}
    {r : Request} (ok : request ctx cfg name rest = .ok r) :
    Create.translate ctx name = .ok r.initializer.packageName ∧
    r.initializer.initPrivate = privacy cfg ∧
    r.initializer.argv = r.initializer.packageName :: rest := by
  unfold request at ok
  cases h : Create.plan ctx name rest (privacy cfg) with
  | error e => rw [h] at ok; cases ok
  | ok plan =>
    rw [h] at ok
    cases ok
    exact Create.plan_success h

theorem rejected {ctx : Spec.Context} {cfg : Layers} {name : String} {err : Spec.Error}
    (failure : Create.translate ctx name = .error err) (rest : List String) :
    request ctx cfg name rest = .error err := by
  unfold request Create.plan
  rw [failure]
  rfl

theorem selected {cfg : Layers} {root : String} {also : Bool} {dirs : List String}
    (h : scope cfg root = .members also dirs) :
    Workspaces.requested cfg ∧ also = cfg.flag "include-workspace-root" ∧
      dirs = ((cfg.values "workspace").map Value.render).map (Path.absolute root) := by
  unfold scope at h
  split at h
  · cases h
    exact ⟨by assumption,rfl,rfl⟩
  · contradiction

theorem no_members (cfg : Layers) (root : String) (noneSelected : cfg.values "workspace" = [])
    (all : cfg.flag "workspaces") :
    scope cfg root = .members (cfg.flag "include-workspace-root") [] := by
  simp [scope,Workspaces.requested,all,noneSelected]

open Lifecycle

theorem no_implicit_grants (cfg : Layers) (payload : List String) (xs : List Build.Item) (links : Bool)
    (h : Build.Hook) (normal : cfg.flag "dangerously-allow-all-scripts" = false)
    (dep : h.item.node.workspace = false) :
    h ∉ (Build.batch ((Reify.cacheAccess policy).build cfg payload) xs links).hooks := by
  apply Reify.denied _ _ _ _ _ h normal dep
  simp [Reify.cacheAccess,policy,AllowScripts.verdict]

end Vnpm.Package.Init.External
