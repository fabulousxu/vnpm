import Vnpm.Lifecycle.Build
import Vnpm.Runtime.BuildScripts

namespace Vnpm.Lifecycle.Build

/-- Flat settings may change review and output handling. The authority to
    run dependency scripts still comes from the checked configuration. -/
theorem captured_permission (checked snapshot : Config.Layers) (cmd : String)
    (entries : Json.Fields) (x : Item) :
    allowed (settings (checked.scriptOptions snapshot cmd) entries) x =
      allowed (settings checked entries) x := by
  rfl

theorem captured_review (checked snapshot : Config.Layers) (cmd : String)
    (kept : cmd ≠ "link" ∧ cmd ≠ "find-dupes")
    (strict : snapshot.enabled "strict-allow-scripts") (entries : Json.Fields) :
    (settings (checked.scriptOptions snapshot cmd) entries).strict = true := by
  simp [settings,Config.Layers.strictScriptReview,Config.Layers.scriptOptions,kept.1,kept.2,strict]

theorem cached_preflight (cfg : Config.Layers) (tree : Graph.Tree)
    (opts : Review.Options) (once : Bool) (strict : cfg.flatStrictScripts) :
    Runtime.BuildScripts.preflight cfg tree opts once =
      (do return CLI.BuildLog.strict cfg (← Runtime.Review.collect tree opts) once) := by
  simp [Runtime.BuildScripts.preflight,Config.Layers.strictScriptReview,strict]

theorem captured_foreground (cfg raw : Config.Layers) (cmd : String)
    (retained : cmd ≠ "link" ∧ cmd ≠ "find-dupes" ∧ cmd ≠ "pack")
    (fg : raw.enabled "foreground-scripts") :
    (cfg.scriptOptions raw cmd).foregroundPackageScripts = true := by
  simp [Config.Layers.foregroundPackageScripts,Config.Layers.scriptOptions,fg,
    retained.1,retained.2.1,retained.2.2]

theorem pack_uses_checked (cfg raw : Config.Layers) :
    (cfg.scriptOptions raw "pack").foregroundPackageScripts = cfg.flag "foreground-scripts" := by
  change (_ || false) = _
  exact Bool.or_false _

theorem scheduled {o : Settings} {xs : List Item} {event : String} {h : Hook}
    (mem : h ∈ queue o xs event) :
    h.item ∈ xs ∧ runnable o h.item ∧ h.event = event ∧
    (h.item.target.pkg.get "scripts").get? event = some h.script ∧ Package.Update.truthy h.script := by
  obtain ⟨x,hx,eq⟩ := List.mem_filterMap.mp mem
  simp [guard, Option.bind_eq_some_iff] at eq
  grind

theorem requires_grant {o : Settings} {h : Hook} (normal : o.bypass = false)
    (dependency : h.item.node.workspace = false) (ready : runnable o h.item) :
    h.item.payload = false ∧ AllowScripts.verdict h.item.identity o.entries = some true := by
  simp [runnable,allowed,normal,dependency] at ready
  exact ready.2

theorem ignored (o : Settings) (xs : List Item) (event : String) (hi : o.ignore) :
    queue o xs event = [] := by
  apply List.eq_nil_iff_forall_not_mem.mpr
  intro h mem
  have ok := (scheduled mem).2.1
  simp [runnable,hi] at ok

def Batch.hooks (b : Batch) := b.before.flatten ++ b.after.flatten

theorem permitted {o : Settings} {xs : List Item} {links : Bool} {h : Hook}
    (mem : h ∈ (batch o xs links).hooks) :
    h.item ∈ xs ∧ runnable o h.item ∧ h.event ∈ events links ∧
    (h.item.target.pkg.get "scripts").get? h.event = some h.script ∧ Package.Update.truthy h.script := by
  have atEvent : ∃ ev ∈ events links, h ∈ queue o xs ev := by
    cases links <;> simp [events,Batch.hooks,batch] at mem ⊢ <;> grind
  obtain ⟨ev,he,hq⟩ := atEvent
  obtain ⟨hin,ok,eq,src,body⟩ := scheduled hq
  rw [← eq] at he src
  exact ⟨hin,ok,he,src,body⟩

theorem refused {o : Settings} {xs : List Item} {links : Bool} {h : Hook}
    (normal : o.bypass = false) (dependency : h.item.node.workspace = false)
    (denied : AllowScripts.verdict h.item.identity o.entries ≠ some true) :
    h ∉ (batch o xs links).hooks := by
  intro mem
  exact denied (requires_grant normal dependency (permitted mem).2.1).2

/-- With no grants, an ordinary dependency cannot contribute a hook
    to any phase, even when script execution has not been disabled. -/
theorem cached_suppresses_queue (cfg : Config.Layers) (entries : Json.Fields)
    (xs : List Item) (event : String) (skip : cfg.flatIgnoreScripts) :
    queue (settings cfg entries) xs event = [] := by
  apply ignored
  simp [settings,Config.Layers.ignorePackageScripts,skip]

theorem ungranted_queue (o : Settings) (xs : List Item) (event : String)
    (normal : o.bypass = false) (empty : o.entries = [])
    (dependencies : ∀ x ∈ xs, x.node.workspace = false) :
    queue o xs event = [] := by
  apply List.eq_nil_iff_forall_not_mem.mpr
  intro h mem
  obtain ⟨found, ready, _⟩ := scheduled mem
  have grant := (requires_grant normal (dependencies _ found) ready).2
  simp [AllowScripts.verdict, empty] at grant

/-- Both calls made by BuildScripts.perform return immediately with no
    IO effects. The bin-linking work between the calls remains independent. -/
theorem ungranted_stages (b : Runtime.BuildScripts.Builder) (o : Settings) (xs : List Item)
    (links : Bool) (normal : o.bypass = false) (empty : o.entries = [])
    (dependencies : ∀ x ∈ xs, x.node.workspace = false) :
    Runtime.BuildScripts.stages b (batch o xs links).before = pure none ∧
    Runtime.BuildScripts.stages b (batch o xs links).after = pure none := by
  have skip (event : String) := ungranted_queue o xs event normal empty dependencies
  cases links <;> simp only [batch,skip, Bool.false_eq_true, ite_true, ite_false,
    List.append_nil, List.cons_append, List.nil_append] <;> exact ⟨rfl,rfl⟩

theorem bins_independent (o : Settings) (xs : List Item) (links : Bool) (hb : o.bins) :
    (batch o xs links).bins = xs.map (·.node) := by simp [batch,hb]

theorem split_links (t : Graph.Tree) (xs : List Item) (x : Item) :
    x ∈ (split t xs).2 ↔ x ∈ xs ∧ x.node.isLink := by
  simp [split, List.partition_eq_filter_filter]

theorem split_excludes_target {t : Graph.Tree} {xs : List Item} {link x : Item}
    (project : t.opts.global = false) (present : link ∈ xs) (isLink : link.node.isLink)
    (target : x.node.location = link.target.location) :
    x ∉ (split t xs).1 := by
  have member : x.node.location ∈ (xs.filter (·.node.isLink)).map (·.target.location) :=
    List.mem_map.mpr ⟨link, List.mem_filter.mpr ⟨present, isLink⟩, target.symm⟩
  simp [split, List.partition_eq_filter_filter, project, Std.HashSet.contains_ofList, member]

end Vnpm.Lifecycle.Build
