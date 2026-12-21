import Vnpm.Graph.Query.Vulnerable
import Vnpm.Proofs.AuditBulk

namespace Vnpm.Graph.Query.Vulnerable

theorem indexed (items : List Node) (name : String) :
    ((items.foldr add ({} : Map (List String)))[name]?).getD [] =
      (items.filter (·.name == name)).map Node.version := by
  induction items with
  | nil => simp
  | cons x xs ih =>
    by_cases h : x.name = name
    · simp [add,h,ih]
    · simp [add,h,Std.HashMap.getElem?_insert,ih]

theorem submitted (items : List Node) (name version : String) :
    (∃ vs, (name,Json.arr vs) ∈ fields items ∧ Json.str version ∈ vs) ↔
    ∃ n ∈ items, visible n = true ∧ n.name = name ∧ n.version = version := by
  constructor
  · rintro ⟨vs,h,hv⟩
    obtain ⟨_,_,eq⟩ := List.mem_map.mp h
    cases eq
    simpa [Audit.Bulk.distinct_member,indexed,and_assoc,and_comm,and_left_comm] using hv
  · rintro ⟨n,mem,shown,rfl,rfl⟩
    let nodes := items.filter visible
    have known : n ∈ nodes := List.mem_filter.mpr ⟨mem,shown⟩
    refine ⟨_,List.mem_map.mpr ⟨n.name,?_,rfl⟩,?_⟩
    · exact (Audit.Bulk.distinct_member ..).mpr ⟨List.mem_map.mpr ⟨n,known,rfl⟩,by simp⟩
    · refine List.mem_map.mpr ⟨n.version,(Audit.Bulk.distinct_member ..).mpr ⟨?_,by simp⟩,rfl⟩
      rw [indexed]
      exact List.mem_map.mpr ⟨n,List.mem_filter.mpr ⟨known,by simp⟩,rfl⟩

theorem public_only (items : List Node) (name version : String) (vs : List Json)
    (member : (name,Json.arr vs) ∈ fields items) (sent : Json.str version ∈ vs) :
    ∃ n ∈ items, n.name = name ∧ n.version = version ∧ n.isRoot = false ∧
      n.location.startsWith "\x00" = false ∧ Package.Update.truthy (n.pkg.get "private") = false := by
  obtain ⟨n,mem,h,nameEq,versionEq⟩ := (submitted ..).mp ⟨vs,member,sent⟩
  exact ⟨n,mem,nameEq,versionEq,by simpa [visible,and_assoc] using h⟩

theorem string_present (values : List Json) (text : String) :
    values.any (·.string? == some text) = true ↔ Json.str text ∈ values := by
  rw [List.any_eq_true]
  constructor
  · rintro ⟨v,mem,eq⟩
    cases v <;> simp [Json.string?] at eq
    exact eq ▸ mem
  · exact fun h => ⟨_,h,by simp [Json.string?]⟩

theorem require_all (cwes : List String) (values : List Json) (h : "*" ∉ cwes) :
    matchCWEs cwes values = true ↔ ∀ key ∈ cwes, Json.str ("CWE-" ++ key) ∈ values := by
  simp only [matchCWEs,ite_eq_right (by simpa using h : ¬cwes.contains "*" = true),List.all_eq_true,string_present]

theorem wildcard (cwes : List String) (values : List Json) (h : "*" ∈ cwes) :
    matchCWEs cwes values = true ↔ values ≠ [] := by
  simp [matchCWEs,h]

theorem severity_required (a : Json) (c : Condition)
    (h : accepts a c = .ok true) : severity c a = true := by
  cases s : severity c a
  · simp [accepts,s,pure,Except.pure] at h
  · rfl

theorem successful_clause (a : Json) (cs : List Condition)
    (h : cs.anyM (accepts a) = .ok true) : ∃ c ∈ cs, accepts a c = .ok true := by
  induction cs with
  | nil => simp [pure,Except.pure] at h
  | cons x xs ih =>
    rw [List.anyM_cons] at h
    cases eq : accepts a x with
    | error => simp [eq,bind,Except.bind] at h
    | ok b =>
      cases b
      · obtain ⟨w,hw,v⟩ := ih (by simpa [eq,bind,Except.bind] using h)
        exact ⟨w,List.mem_cons_of_mem _ hw,v⟩
      · exact ⟨x,by simp,eq⟩

theorem selected_conditions (version : String) (cs : List Condition) (a : Json)
    (h : selected version cs a = .ok true) :
    affected version a = .ok true ∧ ∃ c ∈ cs, accepts a c = .ok true := by
  cases e : affected version a with
  | error => simp [selected,e,bind,Except.bind] at h
  | ok b =>
    cases b
    · simp [selected,e,bind,Except.bind,pure,Except.pure] at h
    · exact ⟨rfl,successful_clause _ _ (by simpa [selected,e,bind,Except.bind] using h)⟩

theorem kept_aux (p : Json → Except Error Bool) (xs acc out : List Json)
    (h : List.filterAuxM p xs acc = .ok out) (x : Json) (mem : x ∈ out) :
    x ∈ acc ∨ x ∈ xs ∧ p x = .ok true := by
  induction xs generalizing acc with
  | nil =>
    simp [List.filterAuxM,pure,Except.pure] at h
    exact Or.inl (h.symm ▸ mem)
  | cons y ys ih =>
    cases he : p y with
    | error => simp [List.filterAuxM,he,bind,Except.bind] at h
    | ok b =>
      cases b <;> simp [List.filterAuxM,he,bind,Except.bind] at h
      · have := ih _ h
        grind
      · have := ih _ h
        grind

theorem inspected (data : Json) (n : Node) (cs : List Condition) (out : List Json)
    (h : inspect data n cs = .ok out) (a : Json) (mem : a ∈ out) :
    a ∈ (data.get n.name).items ∧ affected n.version a = .ok true ∧
      ∃ c ∈ cs, accepts a c = .ok true := by
  cases isNull : data == Json.null
  case true =>
    cases he : data.get n.name <;>
      simp [inspect,isNull,he,bind,Except.bind,throw] at h
  cases he : data.get n.name <;> simp [inspect,isNull,he,pure,Except.pure,throw] at h
  · subst out
    contradiction
  next xs =>
    unfold List.filterM at h
    cases e : List.filterAuxM (selected n.version cs) xs [] <;>
      simp [e,bind,Except.bind,pure,Except.pure] at h
    subst out
    obtain ⟨input,chosen⟩ := (kept_aux _ _ _ _ e a (List.mem_reverse.mp mem)).resolve_left (by simp)
    exact ⟨input,selected_conditions _ _ _ chosen⟩

end Vnpm.Graph.Query.Vulnerable
