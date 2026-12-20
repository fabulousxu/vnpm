import Vnpm.Lifecycle.Build

namespace Vnpm.Lifecycle.Build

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

theorem bins_independent (o : Settings) (xs : List Item) (links : Bool) (hb : o.bins) :
    (batch o xs links).bins = xs.map (·.node) := by simp [batch,hb]

end Vnpm.Lifecycle.Build
