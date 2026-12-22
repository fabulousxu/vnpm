import Vnpm.Lifecycle.Reify
import Vnpm.Lifecycle.LinkedBuild
import Vnpm.Proofs.Build
import Vnpm.Proofs.Object

namespace Vnpm.Lifecycle.Reify

open Config Graph Build

theorem root_iff {dry globalMode ignore changed : Bool} {pkg cmd : Json} {event : String} :
    (event,cmd) ∈ root dry globalMode ignore changed pkg ↔
    dry = false ∧ globalMode = false ∧ ignore = false ∧ changed = true ∧
    event ∈ changes ∧ (pkg.get "scripts").get? event = some cmd ∧ Package.Update.truthy cmd := by
  unfold root
  split
  · simp_all <;> grind
  · simp [List.mem_filterMap,guard,Option.bind_eq_some_iff]
    grind

theorem denied (a : Access) (cfg : Layers) (payload : List String) (xs : List Item) (links : Bool)
    (h : Hook) (normal : cfg.flag "dangerously-allow-all-scripts" = false)
    (dep : h.item.node.workspace = false) (missing : AllowScripts.verdict h.item.identity a.grants.entries ≠ some true) :
    h ∉ (batch (a.build cfg payload) xs links).hooks :=
  refused normal dep missing

theorem bundled {a : Access} {cfg : Layers} {payload : List String} {xs : List Item} {links : Bool}
    {h : Hook} (normal : cfg.flag "dangerously-allow-all-scripts" = false) (part : h.item.payload = true) :
    h ∉ (batch (a.build cfg payload) xs links).hooks := by
  intro mem
  have ok := (permitted mem).2.1
  simp [runnable, allowed, Access.build, settings, normal, part] at ok

theorem review_only (a : Access) (cfg : Layers) (payload : List String) (entries : Json.Fields)
    (owners : List String) (xs : List Item) (links : Bool) :
    batch ({a with review := some entries,owners}.build cfg payload) xs links =
      batch (a.build cfg payload) xs links := by
  rfl

theorem inert_not_pending {a : Access} {cfg : Layers} {inert : Locations} {t : Tree}
    {n : Node} {s : ScriptIdentity.Subject} (inactive : inert.contains n.location) :
    Review.pending (a.options cfg inert) t n s = false := by
  simp [Review.pending,Review.candidate,Review.included,Access.options,inactive]

theorem record_scripts (n : Node) (data : Json) :
    (remember n data).pkg.get? "scripts" = some data :=
  Json.get_set _ _ _

theorem preserve_fields {key : String} (other : key ≠ "scripts") (n : Node) (data : Json) :
    (remember n data).pkg.get? key = n.pkg.get? key :=
  Json.get_set_other other _ _

theorem no_cache_hooks (policy : AllowScripts.Resolution) (dry globalMode ignore changed : Bool)
    (pkg : Json) : (cacheAccess policy).hooks dry globalMode ignore changed pkg = [] := by
  rfl

theorem ordinary_hooks (cmd : String) (policy : AllowScripts.Resolution)
    (dry globalMode ignore changed : Bool) (pkg : Json) :
    (explicit cmd policy).hooks dry globalMode ignore changed pkg = root dry globalMode ignore changed pkg := by
  rfl

theorem cache_requires_grant {policy : AllowScripts.Resolution} {cfg : Layers}
    {payload : List String} {xs : List Item} {links : Bool} {h : Hook}
    (normal : cfg.flag "dangerously-allow-all-scripts" = false)
    (mem : h ∈ (batch ((cacheAccess policy).build cfg payload) xs links).hooks) :
    h.item.payload = false ∧ AllowScripts.verdict h.item.identity policy.entries = some true := by
  have ok := (permitted mem).2.1
  simp [runnable,allowed,Access.build,cacheAccess,settings,normal] at ok
  exact ok.2

theorem explicit_workspace (cmd : String) (policy : AllowScripts.Resolution)
    (cfg : Layers) (payload : List String) (x : Item)
    (member : x.node.workspace = true) (separate : x.payload = false) :
    allowed ((explicit cmd policy).build cfg payload) x = true := by
  simp [allowed,Access.build,explicit,member,separate]

theorem no_cache_proxy (policy : AllowScripts.Resolution) (cfg : Layers) (global : Bool) :
    LinkedBuild.includeRoot ((cacheAccess policy).build cfg) global = false := by
  simp [LinkedBuild.includeRoot, Access.build, cacheAccess]

theorem same_identity {a : Access} {o : Settings} {pkg : String → Option Json}
    {x y : Item} (found : a.evidence o pkg x = some y) :
    a.oneOff = true ∧ o.strict = true ∧ o.ignore = false ∧ o.bypass = false ∧
    x.node.isLink = false ∧ y.identity = x.identity ∧ y.node = x.node ∧
    y.payload = x.payload ∧ y.target.path = x.target.path ∧
    ∃ data, pkg x.node.location = some data ∧ Package.Update.truthy (data.get "hasInstallScript") ∧
      y.target.pkg.get? "scripts" = some (data.get "scripts") := by
  simp [Access.evidence,Option.bind_eq_some_iff,guard] at found
  obtain ⟨⟨a,b,c,e,f⟩,d,hd,marker,rfl⟩ := found
  exact ⟨a,b,c,e,f,rfl,rfl,rfl,rfl,d,hd,marker,record_scripts ..⟩

theorem no_project_evidence (cmd : String) (policy : AllowScripts.Resolution)
    (o : Settings) (pkg : String → Option Json) (x : Item) :
    (explicit cmd policy).evidence o pkg x = none := by
  rfl

end Vnpm.Lifecycle.Reify
