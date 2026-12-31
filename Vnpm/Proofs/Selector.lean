import Vnpm.Graph.Query.Evaluate
import Vnpm.Proofs.PackageOrder

namespace Vnpm.Graph.Query

namespace Subject

variable {tree : Tree}

theorem generated {templates : List String} {scope : Option Subject} {generation next : Nat}
    {items : List Subject} (ok : instantiate tree templates scope generation = .ok (items,next)) :
    next = generation + 1 ∧ items = templates.map (fun loc =>
      missing loc generation ((scope.map fromSelector).getD true)) := by
  unfold instantiate at ok
  split at ok <;> split at ok <;> cases ok
  exact ⟨rfl,rfl⟩

theorem link_without_target {loc : String} {n : Node} (node : tree.node? loc = some n)
    (link : n.isLink) (first : String) (rest : List String) (generation : Nat) :
    instantiate tree (first :: rest) (some (.node loc)) generation =
      .error ⟨"", "must provide realpath for Link node"⟩ := by
  simp [instantiate,location,node,link]
  rfl

theorem empty_scan (scope : Option Subject) (generation : Nat) :
    instantiate tree [] scope generation = .ok ([],generation+1) := by
  simp [instantiate]
  rfl

theorem template_order {templates : List String} {scope : Option Subject} {generation next : Nat}
    {items : List Subject} (ok : instantiate tree templates scope generation = .ok (items,next)) :
    items.map location = templates := by
  rw [(generated ok).2]
  simp [Function.comp_def, location]

theorem fresh {xs ys : List String} {a b : Option Subject} {start next final : Nat}
    {first second : List Subject}
    (left : instantiate tree xs a start = .ok (first,next))
    (right : instantiate tree ys b next = .ok (second,final)) :
    ∀ item ∈ first, item ∉ second := by
  obtain ⟨rfl,rfl⟩ := generated left
  rw [(generated right).2]
  simp only [List.mem_map]
  rintro _ ⟨_,_,rfl⟩ ⟨_,_,equal⟩
  cases equal

theorem location_of_success {item : Subject} {loc : String}
    (ok : item.targetLocation = .ok loc) :
    loc = item.location ∧ item ≠ .absent ∧ item.fromSelector = false := by
  cases item with
  | node => cases ok; exact ⟨rfl,by simp,rfl⟩
  | absent => contradiction
  | missing key gen selector =>
    cases selector
    · cases ok
      exact ⟨rfl,by simp,rfl⟩
    · contradiction

theorem targets {items : List Subject} {result : List String}
    (ok : items.mapM targetLocation = .ok result) : result = items.map location := by
  induction items generalizing result with
  | nil => cases ok; rfl
  | cons item rest ih =>
    rw [List.mapM_cons] at ok
    cases h : item.targetLocation with
    | error => simp [h, bind, Except.bind] at ok
    | ok key =>
      cases t : rest.mapM targetLocation with
      | error => simp [h, t, bind, Except.bind] at ok
      | ok tail =>
        simp [h, t, bind, Except.bind, pure, Except.pure] at ok
        rw [← ok, (location_of_success h).1, ih t, List.map_cons]

theorem independent {s : EvalState} {a b : Subject} (other : a ≠ b) (note : Json) :
    annotation (annotate s a note) b = annotation s b := by
  simp [annotation, annotate, Std.HashMap.getElem?_insert, other]

theorem current (s : EvalState) (item : Subject) (note : Json) :
    annotation (annotate s item note) item = note := by
  simp [annotation, annotate]

end Subject

theorem NodeFilter.selected {test : NodeFilter} {t : Tree} {items result : List Subject}
    (ok : test.select t items = .ok result) (x : Subject) :
    x ∈ result ↔ x ∈ items ∧ test.accepts t x = true := by
  unfold NodeFilter.select at ok
  cases h : Subject.require items test.path.1 test.path.2.head? with
  | error e => simp [h,bind,Except.bind] at ok
  | ok val =>
    simp [h,bind,Except.bind,pure,Except.pure] at ok
    rw [← ok]
    exact List.mem_filter

theorem deduped_target {ctx : Context} {scope : Option Subject} {items result : List Subject}
    {loc : String} {node : Node} (found : ctx.tree.node? loc = some node)
    (ok : byPseudo ctx scope items "deduped" "" = .ok result) :
    Subject.node loc ∈ result ↔ Subject.node loc ∈ items ∧ 1 < (ctx.tree.edgesIn node.target).length := by
  change NodeFilter.select (.above .targetIncoming 1) ctx.tree items = .ok result at ok
  rw [NodeFilter.selected ok]
  simp [NodeFilter.accepts,Degree.read,Subject.location,found]

theorem invalid_exists {ctx : Context} {scope : Option Subject} {items result : List Subject}
    (ok : byPseudo ctx scope items "invalid" "" = .ok result) (x : Subject) :
    x ∈ result ↔ x ∈ items ∧ ∃ e ∈ ctx.tree.edgesIn x.location, e.problem = some .invalid := by
  change NodeFilter.select .invalidEdge ctx.tree items = .ok result at ok
  rw [NodeFilter.selected ok]
  simp [NodeFilter.accepts]

theorem deduped_missing (ctx : Context) (scope : Option Subject) (loc : String) (gen : Nat) :
    byPseudo ctx scope [.missing loc gen true] "deduped" "" =
      .error (Vulnerable.readError "undefined" "edgesIn") := by
  rfl

theorem prod_selector (ctx : Context) (loc : String) (gen : Nat) :
    byKind ctx [.missing loc gen true] "prod" = .ok [.missing loc gen true] := by
  rfl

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

theorem child_iff (ctx : Context) (prior candidates selected : List Subject)
    (h : combine ctx ">" prior candidates = .ok selected) (item : Subject) :
    item ∈ selected ↔ item ∈ candidates ∧ ∃ n, ctx.tree.node? item.location = some n ∧
      ∃ parent ∈ parents ctx n, ∃ prev ∈ prior, ∃ p, ctx.tree.node? prev.location = some p ∧ p.target = parent := by
  simp [combine, pure, Except.pure] at h
  subst selected
  simp [parent_iff, List.mem_filterMap, Option.map_eq_some_iff]

theorem sibling_excludes (ctx : Context) (prior candidates selected : List Subject)
    (h : combine ctx "~" prior candidates = .ok selected) (loc : Subject) (hl : loc ∈ selected) :
    loc ∈ candidates ∧ loc ∉ prior := by
  simp [combine, pure, Except.pure] at h
  subst selected
  simp at hl
  exact ⟨hl.1, hl.2.1⟩

theorem direct_children_empty (ctx : Context) (prior : List Subject) :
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

theorem leading_child_empty (ctx : Context) (initial candidates : List Subject) :
    combine ctx ">" ((groupStart false).items initial ctx.inventory []) candidates = .ok [] := by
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

theorem location_perm {α : Type} (key : α → String) (items result : List α) (reply : Option Json)
    (ok : sortLocations key items reply = some result) : result.Perm items := by
  cases reply with
  | none =>
    obtain rfl := Option.some.inj ok
    unfold Collate.sortBy
    simpa [Function.comp_def] using
      (List.mergeSort_perm (items.map fun loc => (Collate.key (key loc),loc))
        (fun a b => Collate.le a.1 b.1)).map Prod.snd
  | some response => exact Archive.PackageOrder.reply_perm .workspace items result response ok

theorem location_count {α : Type} (key : α → String) (items result : List α) (rows : List Json)
    (ok : sortLocations key items (some (.arr rows)) = some result) : rows.length = items.length :=
  Archive.PackageOrder.reply_count .workspace items result rows ok

theorem location_wrong_count {α : Type} (key : α → String) (items : List α) (rows : List Json) (bad : rows.length ≠ items.length) :
    sortLocations key items (some (.arr rows)) = none := by
  cases h : sortLocations key items (some (.arr rows)) with
  | none => rfl
  | some result => exact (bad (location_count _ _ _ _ h)).elim

theorem location_synthetic (loc : String) (missing : synthetic loc) :
    locationKey loc = "undefined" := by simp [locationKey,missing]

end Vnpm.Graph.Query
