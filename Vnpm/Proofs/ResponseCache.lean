import Vnpm.Registry.ResponseCache

namespace Vnpm.Registry.ResponseCache

open Http

theorem public_headers (headers : Headers) (allowed : List String) (k : String) (v : Json)
    (mem : (k, v) ∈ headerPairs headers allowed) :
    k ∈ allowed ∧ sensitive k = false ∧ ∃ text, headers.lookup k = some text ∧ v = .str text := by
  simp [headerPairs, guard, Option.bind_eq_some_iff] at mem
  obtain ⟨key, h, safe, value, found, rfl, rfl⟩ := mem
  exact ⟨h, safe, value, found, rfl⟩

theorem match_url (req : Request) (e : Cache.Entry) (h : compatible req e = true) :
    e.key = Cache.requestKey req.url ∧ (e.metadata.getD .null).text "url" = req.url := by
  simp [compatible] at h
  exact ⟨h.1.1.1.1.2, h.1.1.1.2⟩

theorem no_store (req : Request) (res : Response) (h : "no-store" ∈ directives res.headers) :
    storable req res = false := by
  simp [storable, h]

theorem no_recache (req : Request) (res : Response) (h : res.cached = true) :
    storable req res = false := by
  simp [storable, h]

theorem error_reuse_limited (status : Nat) (entry : Cache.Entry) (now : Int)
    (h : reuseOnError status entry now = true) :
    status ∈ [500, 502, 503, 504] ∧ fresh entry now true = true := by
  simpa [reuseOnError] using h

theorem compact_valid (es : List Cache.Entry) (e : Cache.Entry) (h : e ∈ compact es) :
    e ∈ es ∧ valid e = true := by
  have aux (rows init : List Cache.Entry) (mem : e ∈ rows.foldl (fun kept row =>
      if valid row && !kept.any (variant row) then row :: kept else kept) init) :
      e ∈ init ∨ e ∈ rows ∧ valid e = true := by
    induction rows generalizing init with
    | nil => exact Or.inl mem
    | cons row rows ih =>
      rw [List.foldl_cons] at mem
      specialize ih _ mem
      split at ih <;> simp_all <;> grind
  have result := aux es.reverse [] h
  simpa using result

end Vnpm.Registry.ResponseCache
