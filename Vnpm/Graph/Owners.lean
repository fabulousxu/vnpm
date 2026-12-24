import Vnpm.Graph.Tree

namespace Vnpm.Graph.Append

/-- Replacing a row more than once still uses its *original* input. The
    result therefore does not depend on deduplication of the keys. -/
def replaceMany {α : Type} (m : Map α) (keys : List String) (f : String → Option α) : Map α :=
  keys.foldl (fun acc key => acc.alter key (fun _ => f key)) m

theorem replaceMany_get {α : Type} (m : Map α) (keys : List String) (f : String → Option α)
    (key : String) :
    (replaceMany m keys f)[key]? = if key ∈ keys then f key else m[key]? := by
  induction keys generalizing m with
  | nil => simp [replaceMany]
  | cons x xs ih =>
    change (replaceMany (m.alter x (fun _ => f x)) xs f)[key]? = _
    rw [ih, Std.HashMap.getElem?_alter]
    by_cases eq : x = key
    · subst x
      simp
    · simp [eq, Ne.symm eq]

def register (m : Map (List String)) (loc : String) (keys : List String) :=
  replaceMany m keys (fun key => some (loc :: m[key]?.getD []))

theorem register_get (m : Map (List String)) (loc : String) (keys : List String) (key : String) :
    (register m loc keys)[key]?.getD [] =
      if keys.contains key then loc :: m[key]?.getD [] else m[key]?.getD [] := by
  by_cases hit : key ∈ keys <;> simp [register, replaceMany_get, hit]

def track (idx : Index) (locs : List String) (m : Map (List String)) :=
  locs.foldl (fun out loc => register out loc (idx.requests loc)) m

theorem track_get (idx : Index) (locs : List String) (m : Map (List String)) (key : String) :
    (track idx locs m)[key]?.getD [] =
      (locs.filter fun loc => (idx.requests loc).contains key).reverse ++ m[key]?.getD [] := by
  induction locs generalizing m with
  | nil => rfl
  | cons x xs ih =>
    change (track idx xs (register m x (idx.requests x)))[key]?.getD [] = _
    rw [ih, register_get, List.filter_cons]
    split <;> simp

def listed (idx : Index) : Bool :=
  let entries := Std.HashSet.ofList idx.order
  idx.nodes.all (fun loc _ => entries.contains loc) && idx.order.all idx.nodes.contains

theorem listed_iff (idx : Index) :
    listed idx ↔ ∀ loc : String, loc ∈ idx.nodes ↔ loc ∈ idx.order := by
  simp only [listed, Bool.and_eq_true, Std.HashMap.all_eq_true_iff_forall_mem_getElem,
    Std.HashSet.contains_ofList, List.contains_iff_mem, List.all_eq_true, Std.HashMap.contains_iff_mem]
  exact ⟨fun h loc => ⟨h.1 loc, h.2 loc⟩, fun h => ⟨fun loc => (h loc).mp, fun loc => (h loc).mpr⟩⟩

end Vnpm.Graph.Append
