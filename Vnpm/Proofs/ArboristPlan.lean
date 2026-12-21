import Vnpm.Runtime.TreeResolve
import Vnpm.Proofs.Arborist

namespace Vnpm.Arborist.Plan

open Config Resolver

theorem isolated (ctx : Config.Context) (o : Options) (src : Source)
    (localOnly : src ≠ .cli) (notDefault : src ≠ .defaults) :
    ((loaded ctx o).config.atSource src).bindings = [] := by
  simp [loaded, Layers.set, localOnly, notDefault]

theorem allowed_input {o : Options} {name : String} {v : Value}
    (entry : (name,v) ∈ forwardedValues o) :
    name ∈ forwarded ∧ ∃ raw, o.arb.get? (Options.camel name) = some raw ∧ value raw = v := by
  simp [forwardedValues, Option.bind_eq_some_iff] at entry
  obtain ⟨key,mem,raw,found,rfl,rfl⟩ := entry
  exact ⟨mem,_,found,rfl⟩

theorem names_exact (v : Json) (field : String) (out : List String)
    (ok : names v field = .ok out) : out.map Json.str = v.items := by
  unfold names at ok
  generalize v.items = entries at ok ⊢
  induction entries generalizing out with
  | nil =>
    rw [List.mapM_nil] at ok
    cases ok; rfl
  | cons x xs ih =>
    rw [List.mapM_cons] at ok
    cases x <;> simp only [bind, Except.bind, throw, throwThe, MonadExceptOf.throw] at ok
    all_goals try contradiction
    simp only [pure, Except.pure] at ok
    split at ok
    · contradiction
    · next ys h =>
        cases ok
        exact congrArg (_ :: ·) (ih ys h)

theorem requests_exact {o : Options} {c : Requests.Change}
    (ok : change o = .ok c) :
    c.add.map Json.str = (o.arb.get "add").items ∧
    c.remove.map Json.str = (o.arb.get "rm").items ∧
    c.update.map Json.str = ((o.arb.get "update").get "names").items ∧
    c.workspaces.map Json.str = (o.arb.get "workspaces").items ∧
    c.updateAll = Package.Update.truthy ((o.arb.get "update").get "all") ∧
    c.includeRoot = o.flag "includeWorkspaceRoot" := by
  simp only [change, bind, Except.bind, pure, Except.pure] at ok
  split at ok
  · contradiction
  split at ok
  · contradiction
  · next a ha =>
    split at ok
    · contradiction
    · next r hr =>
      split at ok
      · contradiction
      · next u hu =>
        split at ok
        · contradiction
        · next w hw =>
          cases ok
          exact ⟨names_exact _ _ _ ha,names_exact _ _ _ hr,names_exact _ _ _ hu,
            names_exact _ _ _ hw,rfl,rfl⟩

theorem invalid_save_type (o : Options) (present : o.flag "saveType" = true)
    (bad : Package.Dependencies.SaveType.parse? (o.arb.text "saveType") = none) :
    ∃ e, change o = .error e := by
  simp only [change, present, bad]
  exact ⟨_,rfl⟩

theorem disabled (v : Json) : enabled v = false ↔ v = .bool false := by
  cases v <;> simp [enabled]
  rename_i b
  cases b <;> decide

theorem lock_disabled (o : Options) (home : String) (lock : Lockfile.Options) :
    (input home o lock).useLock = false ↔ o.arb.get "packageLock" = .bool false := by
  exact disabled _

theorem save_disabled (o : Options) :
    save o = false ↔ o.arb.get "save" = .bool false := by
  exact disabled _

theorem graph_selection (o : Options) (home : String) (lock : Lockfile.Options) :
    let g := (input home o lock).graph
    g.root = o.arb.text "path" ∧ g.global = o.flag "global" ∧
      g.installLinks = o.flag "installLinks" ∧ g.legacyPeerDeps = o.flag "legacyPeerDeps" ∧
      g.home = home := by
  exact ⟨rfl,rfl,rfl,rfl,rfl⟩

end Vnpm.Arborist.Plan

namespace Vnpm.Runtime

theorem HttpClient.Client.arborist_cache (cl : HttpClient.Client) (dir : String)
    (direct : cl.profile = .arborist dir) : cl.cachePath.toString = dir := by
  simp [HttpClient.Client.cachePath, direct]

theorem TreeResolve.project_options {sol : Resolve.Solution} {tree : Graph.Tree} {omitResolved : Bool}
    {state : Lockfile.State} (ok : projectLock sol tree omitResolved = .ok state) :
    state.options = {sol.state.options with hidden := false} := by
  unfold projectLock at ok
  rw [Arborist.Save.rebuild_options ok]

end Vnpm.Runtime
