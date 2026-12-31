import Vnpm.Commands.Init
import Vnpm.Proofs.InitWorkspace

namespace Vnpm.InitCommand

open CLI Config Package Vnpm.Runtime Lifecycle

/-- The real command rejects a conflicting grant before reading or
    writing any template, registering workspaces or installing. -/
theorem preflight_conflict (scope : InitChannel.Scope) (loaded : Loaded) (doc : CommandDoc) (raw : List String)
    (enabled : Policy.checkWorkspace loaded.config
      ((loaded.config.values "workspace").map Value.render))
    (conflict : Policy.projectConflict loaded.config) :
    workspaces scope loaded doc raw =
      pure (commandError loaded.config "EALLOWSCRIPTS" Policy.projectMessage) := by
  have plan := (Init.workspacePlan_forbidden _ loaded.paths.localPrefix _).mpr ⟨enabled, conflict⟩
  unfold workspaces
  dsimp only
  rw [plan]

/-- Both initial and refreshed policies use the same CLI configuration.
    For an approved strict update a different manifest cannot acquire
    a new CLI/project conflict. It can change the approved packages. -/
theorem preflight_allows_manifest (cfg : Layers) (root : String) (filters dirs : List String)
    (includeRoot : Bool) (ctx : Spec.Context) (pkg : Json)
    (plan : Init.workspacePlan cfg root filters = .needsReify includeRoot dirs)
    (strict : Lifecycle.Reify.strict cfg) :
    ∃ policy, AllowScripts.resolve ctx cfg pkg = .ok policy := by
  obtain ⟨safe, update, names, _⟩ := (Init.workspacePlan_update _ _ _ _ _).mp plan
  have check : Policy.checkWorkspace cfg filters := by
    simp [Policy.checkWorkspace, update, names, Lifecycle.Reify.strict] at strict ⊢
    exact strict
  have valid : Policy.projectConflict cfg = false := by
    cases h : Policy.projectConflict cfg
    · rfl
    · exact absurd ⟨check, h⟩ safe
  simp [AllowScripts.resolve, valid, pure, Except.pure]

/-- Nonempty updates after a root template re-read the policy. This
    equality includes IO errors as well as the precise state handed to
    the update and never assumes the config read was successful. -/
theorem root_policy (loaded : Loaded) (doc : CommandDoc) (first : String) (others : List String)
    (prepared : Implicit.Snapshot) (s : ST.Internal.Void IO.RealWorld) :
    finishWorkspaces loaded doc true (first :: others) prepared s =
      match Runtime.Reify.implicitPolicy loaded true s with
      | .error e t => .error e t
      | .ok (.error err) t => .ok err t
      | .ok (.ok policy) t => WorkspaceUpdate.run loaded doc (first :: others) policy t := by
  simp only [finishWorkspaces, List.isEmpty_cons, Bool.not_false, Bool.and_true, ite_true]
  change EST.bind (Runtime.Reify.implicitPolicy loaded true) _ s = _
  unfold EST.bind
  cases Runtime.Reify.implicitPolicy loaded true s with
  | error => rfl
  | ok policy => cases policy <;> rfl

/-- The first decision skipped installation. If a later template enables
    it, the command checks the live policy even without a root template. -/
theorem newly_enabled (loaded : Loaded) (doc : CommandDoc) (root : Bool)
    (first : String) (others : List String)
    (prepared : Implicit.Snapshot) (s : ST.Internal.Void IO.RealWorld) :
    finishWorkspaces loaded doc (Init.Custom.refreshPolicy false root) (first :: others) prepared s =
      match Runtime.Reify.implicitPolicy loaded true s with
      | .error e t => .error e t
      | .ok (.error err) t => .ok err t
      | .ok (.ok policy) t => WorkspaceUpdate.run loaded doc (first :: others) policy t :=
  root_policy loaded doc first others prepared s

theorem reuse_preflight (loaded : Loaded) (doc : CommandDoc) (includeRoot : Bool)
    (members : List String) (prepared : Lifecycle.Implicit.Snapshot)
    (unchanged : includeRoot = false ∨ members = []) :
    finishWorkspaces loaded doc includeRoot members prepared =
      WorkspaceUpdate.run loaded doc members prepared := by
  rcases unchanged with rfl | rfl <;> simp [finishWorkspaces]

end Vnpm.InitCommand
