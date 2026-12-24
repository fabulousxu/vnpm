import Vnpm.Graph.Query.Evaluate
import Vnpm.Proofs.PackageOrder

namespace Vnpm.Graph.Query

theorem attr_iff (m : Matcher) (pkg : Json) :
    m.test pkg ↔ ∃ obj ∈ m.objects pkg, m.matches obj := by
  simp [Matcher.test, List.any_eq_true]

theorem existence (m : Matcher) (pkg : Json) (h : m.op = "") :
    m.test pkg ↔ ∃ obj ∈ m.objects pkg, Package.Update.truthy (obj.get m.property) := by
  simp [attr_iff, Matcher.matches, h]

theorem parent_iff (ctx : Context) (prior : Locations) (loc : String) :
    hasParent ctx prior loc ↔ ∃ n, ctx.tree.node? loc = some n ∧
        ∃ parent ∈ parents ctx n, parent ∈ prior := by
  cases h : ctx.tree.node? loc <;> simp [hasParent, h, List.any_eq_true]

theorem child_iff (ctx : Context) (prior candidates selected : List String)
    (h : combine ctx ">" prior candidates = .ok selected) (loc : String) :
    loc ∈ selected ↔ loc ∈ candidates ∧ ∃ n, ctx.tree.node? loc = some n ∧
      ∃ parent ∈ parents ctx n, ∃ prev ∈ prior, ∃ p, ctx.tree.node? prev = some p ∧ p.target = parent := by
  simp [combine, pure, Except.pure] at h
  subst selected
  simp [parent_iff, List.mem_filterMap, Option.map_eq_some_iff]

theorem sibling_excludes (ctx : Context) (prior candidates selected : List String)
    (h : combine ctx "~" prior candidates = .ok selected) (loc : String) (hl : loc ∈ selected) :
    loc ∈ candidates ∧ loc ∉ prior := by
  simp [combine, pure, Except.pure] at h
  subst selected
  simp at hl
  exact ⟨hl.1, hl.2.1⟩

theorem direct_children_empty (ctx : Context) (prior : List String) :
    combine ctx ">" prior [] = .ok [] := by
  simp [combine]
  rfl

theorem later_group_empty {α : Type} (initial inventory current : List α) :
    (groupStart false).items initial inventory current = [] := rfl

theorem explicit_relation {α : Type} (initial inventory current : List α)
    (op : String) (kind : op ≠ "") (first : Bool) :
    (candidatesFor first op).items initial inventory current = inventory := by
  simp [candidatesFor,kind,Input.items]

theorem simple_items {α : Type} (initial inventory current : List α) (first : Bool) :
    (candidatesFor first "").items initial inventory current =
      if first then initial else current := by cases first <;> rfl

theorem leading_child_empty (ctx : Context) (initial candidates : List String) :
    combine ctx ">" ((groupStart false).items initial ctx.tree.order []) candidates = .ok [] := by
  simp [groupStart,Input.items,combine,pure,Except.pure]
  intro loc _
  rw [← Bool.not_eq_true]
  simp [parent_iff]

/-- String comparisons retain empty strings under JS's falsy-attribute rule. -/
theorem attr_string (m : Matcher) (s : String) (op : m.op = "=") :
    m.accepts (.str s) = if m.insensitive then JS.lower s == JS.lower m.value else s == m.value := by
  have original : (if Package.Update.truthy (.str s) then Json.str s else .str "") = .str s := by
    by_cases empty : s = ""
    · simp [empty]
    · simp [Package.Update.truthy,empty]
  unfold Matcher.accepts
  rw [original]
  cases m.insensitive <;> simp [op]

theorem attr_insensitive (m : Matcher) (s : String) (op : m.op = "=") (flag : m.insensitive) :
    m.accepts (.str s) ↔ JS.lower s = JS.lower m.value := by
  simp [attr_string m s op,flag]

theorem attr_exact (m : Matcher) (s : String) (op : m.op = "=") (flag : m.insensitive = false) :
    m.accepts (.str s) ↔ s = m.value := by
  simp [attr_string m s op,flag]

theorem location_perm (items result : List String) (reply : Option Json)
    (ok : sortLocations items reply = some result) : result.Perm items := by
  cases reply with
  | none =>
    obtain rfl := Option.some.inj ok
    unfold Collate.sortBy
    simpa [Function.comp_def] using
      (List.mergeSort_perm (items.map fun loc => (Collate.key (locationKey loc),loc))
        (fun a b => Collate.le a.1 b.1)).map Prod.snd
  | some response => exact Archive.PackageOrder.reply_perm .workspace items result response ok

theorem location_count (items result : List String) (rows : List Json)
    (ok : sortLocations items (some (.arr rows)) = some result) : rows.length = items.length :=
  Archive.PackageOrder.reply_count .workspace items result rows ok

theorem location_wrong_count (items : List String) (rows : List Json) (bad : rows.length ≠ items.length) :
    sortLocations items (some (.arr rows)) = none := by
  cases h : sortLocations items (some (.arr rows)) with
  | none => rfl
  | some result => exact (bad (location_count _ _ _ h)).elim

theorem location_synthetic (loc : String) (missing : synthetic loc) :
    locationKey loc = "undefined" := by simp [locationKey,missing]

end Vnpm.Graph.Query
