import Vnpm.Api.ArbOverrides
import Vnpm.Proofs.ApiArbEdge
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbOverrides

open Graph.OverrideSet ArbDecision Package

theorem wire_child (read : String → Bool) :
    follow read (policy.get "child") = .bool (child.run read) :=
  ArbEdge.follow_correct child id Json.bool read (by intro v; rfl)

theorem wire_equality (read : String → Bool) :
    follow read (policy.get "equality") = (equality.run read).json :=
  ArbEdge.follow_correct equality id Equality.json read (by intro v; cases v <;> rfl)

theorem wire_pair (read : String → Bool) :
    follow read (policy.get "comparePair") = .bool (comparePair.run read) :=
  ArbEdge.follow_correct comparePair id Json.bool read (by intro v; rfl)

theorem wire_specificity (read : String → Bool) :
    follow read (policy.get "specificity") = .str (code (specificity.run read)) :=
  ArbEdge.follow_correct specificity id (Json.str ∘ code) read (by intro v; rfl)

theorem child_order (read : String → Bool) :
    child.run read = (read "present" && read "value" && read "children") ∧
    child.trace read = "present" ::
      (if read "present" then "value" :: (if read "value" then ["children"] else []) else []) := by
  cases p : read "present" <;> cases v : read "value" <;>
    simp [child, requireAll, Tree.run, Tree.trace, p, v]

theorem equality_result (read : String → Bool) :
    equality.run read =
      if read "same" then .equal
      else if read "present" && read "key" && read "value" && read "children" then
        if read "parent" then .parents else if read "otherParent" then .different else .equal
      else .different := by
  simp [equality, Tree.run, ArbNodeFlags.requireAll_run, Bool.and_assoc]

theorem equality_observations (read : String → Bool) :
    (read "same" = true → equality.trace read = ["same"]) ∧
    ("parent" ∈ equality.trace read ↔ read "same" = false ∧ read "present" = true ∧
      read "key" = true ∧ read "value" = true ∧ read "children" = true) ∧
    ("otherParent" ∈ equality.trace read ↔ "parent" ∈ equality.trace read ∧ read "parent" = false) := by
  cases s : read "same" <;> simp [equality, Tree.trace, s, requireAll, and_assoc]

theorem comparable_pair (read : String → Bool) :
    comparePair.run read = true ↔ read "present" = true ∧ read "same" = false ∧
      read "equal" = false ∧ read "reference" = false ∧ read "otherReference" = false := by
  simp [comparePair, Tree.run]

theorem references_order (read : String → Bool) :
    ("reference" ∈ comparePair.trace read ↔ read "present" = true ∧ read "same" = false ∧
      read "equal" = false) ∧
    ("otherReference" ∈ comparePair.trace read ↔ "reference" ∈ comparePair.trace read ∧
      read "reference" = false) := by
  simp [comparePair, Tree.trace, and_assoc]

theorem specificity_graph (read : String → Bool) :
    specificity.run read = select (read "inside") (read "outside") (fun _ => read "conflict") ∧
    ("outside" ∈ specificity.trace read ↔ read "inside" = false) ∧
    ("conflict" ∈ specificity.trace read ↔ read "inside" = false ∧ read "outside" = false) := by
  cases i : read "inside" <;> cases o : read "outside" <;>
    simp [specificity, select, Tree.run, Tree.trace, i, o]

theorem wire_node (read : String → Bool) :
    follow read (policy.get "node") = .bool (node.run read) :=
  ArbEdge.follow_correct node id Json.bool read (by intro v; rfl)

theorem wire_edge (read : String → Bool) :
    follow read (policy.get "edge") = (edge.run read).json :=
  ArbEdge.follow_correct edge id Action.json read (by intro v; cases v <;> rfl)

theorem wire_source (read : String → Bool) :
    follow read (policy.get "source") = (source.run read).json :=
  ArbEdge.follow_correct source id Action.json read (by intro v; cases v <;> rfl)

theorem wire_target (read : String → Bool) :
    follow read (policy.get "target") = (target.run read).json :=
  ArbEdge.follow_correct target id Action.json read (by intro v; cases v <;> rfl)

theorem node_order (read : String → Bool) :
    node.run read = (read "sameName" && (read "selector" || read "value")) ∧
    ("selector" ∈ node.trace read ↔ read "sameName" = true) ∧
    ("value" ∈ node.trace read ↔ read "sameName" = true ∧ read "selector" = false) := by
  cases a : read "sameName" <;> cases b : read "selector" <;>
    simp [node,Tree.run,Tree.trace,a,b]

theorem edge_order (read : String → Bool) :
    ("wildcard" ∈ edge.trace read ↔ read "sameName" = true) ∧
    ("raw" ∈ edge.trace read ↔ read "sameName" = true ∧ read "wildcard" = false) ∧
    (edge.run read = .effective ↔ "raw" ∈ edge.trace read ∧ read "raw" = false) := by
  cases a : read "sameName" <;> cases b : read "wildcard" <;> cases c : read "raw" <;>
    simp [edge,Tree.run,Tree.trace,a,b,c]

/-- An alias only requests its nested spec. A Git spec with no truthy
    range does not trigger a second selector read or an intersection. -/
theorem source_order (read : String → Bool) :
    (read "alias" = true → source.trace read = ["alias"] ∧ source.run read = .subSpec) ∧
    (read "git" = true → target.trace read = ["git","hasRange"] ∧
      target.run read = if read "hasRange" then .gitRange else .reject) := by
  constructor <;> intro h <;> simp [source,target,Tree.run,Tree.trace,h]

/-- Stable node observations select the same first visible rule as the graph. -/
theorem node_graph (t : Table) (path : Path) (name version : String) :
    let read := fun (r : Rule) (k : String) =>
      if k == "sameName" then r.name == name
      else if k == "selector" then matchesVersion version r.selector
      else r.value.string?.any (matchesVersion version)
    (t.visible path).find? (fun r => match follow (read r) (policy.get "node") with
      | .bool hit => hit | _ => false) = t.nodeRule path name version := by
  simp only [Table.nodeRule,wire_node,(node_order _).1]
  rfl

private def gitRange? (p : Spec.Result) : Option String :=
  match p.source with
  | .git g => g.attrs.range
  | _ => none

private def inspectSpec (p : Spec.Result) (k : String) : Bool :=
  if k == "hasRange" then (gitRange? p).any (!·.isEmpty) else p.type == k

/-- Interpret a field on the parser result. The outer none would indicate
    a missing field or unknown action. Comparator errors remain observable. -/
private def compareField (p : Spec.Result) (selector : String) :
    Json → Option (Except Graph.OverrideSet.Error Bool)
  | .bool hit => some (.ok hit)
  | .str "gitRange" => (gitRange? p).map (overlaps · selector)
  | .str "fetchSpec" => p.fetch?.map (overlaps · selector)
  | _ => none

private def compareSpec (p : Spec.Result) (selector : String) :
    Option (Except Graph.OverrideSet.Error Bool) :=
  match follow (inspectSpec p) (policy.get "source") with
  | .str "subSpec" => do
    let .alias req c := p.source | none
    let sub : Spec.Result := ⟨req,.registry c⟩
    compareField sub selector (follow (inspectSpec sub) (policy.get "target"))
  | answer => compareField p selector answer

/-- Interpret the host's stable fields on a name@spec request. Unknown
    fields are not silently interpreted as either success or rejection. -/
def wireAccepts (r : Rule) (ctx : Spec.Context) (name raw fallback : String) :
    Option (Except Graph.OverrideSet.Error Bool) := do
  let read := fun (key : String) =>
    if key == "sameName" then r.name == name
    else if key == "wildcard" then r.selector == "*" else !raw.isEmpty
  match follow read (policy.get "edge") with
  | .bool hit => return .ok hit
  | .str field =>
    let input ← [("rawSpec",raw),("spec",fallback)].lookup field
    match Spec.parse ctx (name ++ "@" ++ input) with
    | .error e => return .error ⟨e.code,e.message⟩
    | .ok p => compareSpec p r.selector
  | _ => none

theorem edge_graph (r : Rule) (ctx : Spec.Context) (name raw fallback : String) :
    wireAccepts r ctx name raw fallback =
      some (r.accepts ctx name (if raw.isEmpty then fallback else raw)) := by
  by_cases same : r.name = name
  · by_cases any : r.selector = "*"
    · simp [wireAccepts,wire_edge,edge,Tree.run,Action.json,Rule.accepts,same,any,pure,Except.pure]
    · simp [wireAccepts,wire_edge,edge,Tree.run,Rule.accepts,same,any]
      by_cases empty : raw = "" <;> simp [empty,Action.json,List.lookup]
      all_goals
        generalize Spec.parse ctx _ = parsed
        cases parsed with
        | error e => rfl
        | ok p =>
          obtain ⟨req,src⟩ := p
          cases src with
          | registry c | alias _ c => cases c <;> rfl
          | path loc =>
            cases h : loc.archive <;> simp [compareSpec,wire_source,source,target,Tree.run,
              inspectSpec,Spec.Result.type,h,Action.json,compareField,bind,Except.bind,Except.mapError,
              pure,Except.pure]
          | remote url => rfl
          | git g =>
            cases h : g.attrs.range <;>
              simp [compareSpec,wire_source,source,target,Tree.run,inspectSpec,Spec.Result.type,
                h,gitRange?,Action.json,compareField,bind,Except.bind,Except.mapError,pure,Except.pure]
            rename_i value
            by_cases noRange : value = "" <;> simp [noRange]
  · simp [wireAccepts,wire_edge,edge,Tree.run,Action.json,Rule.accepts,same,pure,Except.pure]

/-- The graph loop agrees with a first-match search using the wire policy.
    A miss falls back to the starting path. An earlier parse or comparison
    error is never hidden by a later match. The default for malformed actions
    can be arbitrary because edge_graph excludes them. -/
theorem table_graph (t : Table) (path : Path) (d : Graph.Dependency)
    (unknown : Except Graph.OverrideSet.Error Bool) :
    (do
      let found ← (t.visible path).findM? fun r =>
        (wireAccepts r t.ctx d.name d.rawSpec d.spec).getD unknown
      return (found.map Rule.path).getD path) = t.edgeRule path d := by
  simp only [edge_graph,Option.getD_some,Table.edgeRule]
  generalize t.visible path = rules
  induction rules with
  | nil => rfl
  | cons r rs ih =>
    rw [List.findM?,List.forIn_cons]
    cases r.accepts t.ctx d.name (if d.rawSpec.isEmpty then d.spec else d.rawSpec) with
    | error _ => rfl
    | ok hit =>
      cases hit
      · exact ih
      · rfl

variable {α β : Type} [BEq β] [Hashable β]

theorem nearest_order (probe write : α → β) (seen : Std.HashSet β) (xs : List α) :
    (nearest probe write seen xs).Sublist xs := by
  induction xs generalizing seen with
  | nil => exact .slnil
  | cons x xs ih =>
    rw [nearest]
    split
    · exact .cons _ (ih _)
    · exact (ih _).cons_cons _

theorem ordered_positions (xs : List Observation) :
    (positions xs).Sublist (List.range' 0 xs.length) := by
  unfold positions
  rw [← List.zipIdx_map_snd 0 xs]
  exact List.Sublist.map _ (nearest_order _ _ _ _)

theorem valid_index (xs : List Observation) (i : Nat) (used : i ∈ positions xs) :
    i < xs.length := by
  have h := (ordered_positions xs).subset used
  simpa using h

theorem positions_nodup (xs : List Observation) : (positions xs).Nodup :=
  (ordered_positions xs).nodup (List.nodup_range')

variable [LawfulBEq β]

theorem fresh (probe write : α → β) (seen : Std.HashSet β) (xs : List α)
    (y : α) (used : y ∈ nearest probe write seen xs) : probe y ∉ seen := by
  induction xs generalizing seen with
  | nil => simp [nearest] at used
  | cons x xs ih =>
    rw [nearest] at used
    split at used
    · exact ih _ used
    · rcases List.mem_cons.mp used with eq | next
      · subst y
        simpa using ‹¬ seen.contains (probe x) = true›
      · intro mem
        exact ih _ next (Std.HashSet.mem_insert.mpr (.inr mem))

/-- This also covers keys with side effects. A committed key cannot
    be probed again successfully in any later ancestor. -/
theorem shadow (probe write : α → β) (seen : Std.HashSet β) (xs : List α) :
    (nearest probe write seen xs).Pairwise (fun x y => write x ≠ probe y) := by
  induction xs generalizing seen with
  | nil => simp [nearest]
  | cons x xs ih =>
    rw [nearest]
    split
    · exact ih _
    · refine List.pairwise_cons.mpr ⟨?_, ih _⟩
      intro y mem eq
      exact fresh probe write _ xs y mem (Std.HashSet.mem_insert.mpr (.inl (by simp [eq])))

/-- For stable fields the output contains precisely the first occurrence
    of each key, including which object it came from. -/
theorem first_match (key : α → β) (seen : Std.HashSet β) (xs : List α) (k : β)
    (newKey : k ∉ seen) :
    (nearest key key seen xs).find? (fun x => key x == k) = xs.find? (fun x => key x == k) := by
  induction xs generalizing seen with
  | nil => rfl
  | cons x xs ih =>
    by_cases eq : key x = k
    · simp [nearest, eq, newKey]
    · rw [nearest]
      split
      · simpa [eq] using ih seen newKey
      · simpa [eq] using ih (seen.insert (key x)) (by simp [eq, newKey])

theorem select_conflict (a b c : Bool) :
    choice a b c = .str "conflict" ↔ a = false ∧ b = false ∧ c = true := by
  cases a <;> cases b <;> cases c <;> simp [choice, select, code]

theorem select_common (a b c : Bool) :
    choice a b c = .str "common" ↔ a = false ∧ b = false ∧ c = false := by
  cases a <;> cases b <;> cases c <;> simp [choice, select, code]

theorem conflict_witness (a b : String) (h : conflicts a b = true) :
    ∃ x y, SemVer.Range.parse a = some x ∧ SemVer.Range.parse b = some y ∧
      x.intersects y = false := by
  cases left : SemVer.Range.parse a <;> cases right : SemVer.Range.parse b <;>
    simp [conflicts,overlaps,SemVer.Range.checkedIntersection,Except.mapError,left,right] at h ⊢
  exact h

theorem wire_intersection (a b : String) :
    (intersection a b).toOption = (overlaps a b).toOption.map Json.bool := by
  unfold intersection overlaps
  cases SemVer.Range.checkedIntersection a b <;> rfl

theorem wire_error (a b : String) (e : Graph.Error) (rejected : overlaps a b = .error e) :
    ∃ err, intersection a b = .error err ∧ err.name = "TypeError" ∧ err.message = e.message := by
  cases h : SemVer.Range.checkedIntersection a b <;> simp [intersection, overlaps, h, Except.mapError] at *
  subst e
  rfl

theorem invalid_selector (a b : String) (bad : (SemVer.Range.parse b).isNone) :
    ∃ e, intersection a b = .error e ∧ e.name = "TypeError" := by
  cases left : SemVer.Range.parse a <;>
    simp [intersection, SemVer.Range.checkedIntersection, left, Option.isNone_iff_eq_none.mp bad]

end Vnpm.Api.ArbOverrides
