import Vnpm.Api.Search
import Vnpm.Proofs.ApiStream

namespace Vnpm.Registry.Search

theorem score_keys {α : Type} (sort : String) (make : Decimal → α) (custom : String → Decimal → α) :
    (scoring sort make custom).map Prod.fst = ["quality","popularity","maintenance"] := by
  unfold scoring
  split <;> rfl

theorem score_override {α : Type} (sort : String) (make : Decimal → α) (a b : String → Decimal → α)
    (forced : sort ∈ ["quality","popularity","maintenance","optimal"]) :
    scoring sort make a = scoring sort make b := by
  simp at forced
  rcases forced with rfl|rfl|rfl|rfl <;> rfl

theorem score_custom {α : Type} (sort : String) (make : Decimal → α) (custom : String → Decimal → α)
    (free : sort ∉ ["quality","popularity","maintenance","optimal"]) :
    scoring sort make custom =
      [("quality",custom "quality" ⟨65,2⟩), ("popularity",custom "popularity" ⟨98,2⟩),
       ("maintenance",custom "maintenance" ⟨5,1⟩)] := by
  simp at free
  unfold scoring
  split <;> simp_all

end Vnpm.Registry.Search

namespace Vnpm.Api.Search

open Request

theorem present (keys : List String) (key : String) (fallback : Decimal) (found : key ∈ keys) :
    option keys key fallback = .option key := by simp [option,found]

theorem missing (keys : List String) (key : String) (fallback : Decimal) (empty : key ∉ keys) :
    option keys key fallback = .literal (.num fallback) := by simp [option,empty,number]

theorem query_keys (keys : List String) (sort : String) :
    (fields keys sort).map Prod.fst = ["text","size","from","quality","popularity","maintenance"] := by
  simp [fields,Registry.Search.score_keys]

theorem positional (keys : List String) (sort : String) :
    (fields keys sort).take 3 =
      [("text",.argument 0),("size",option keys "limit" 20),("from",option keys "from" 0)] := by
  rfl

theorem no_change (keys : List String) (sort : String) (detail : Bool) :
    let p := request keys sort detail
    p.method = none ∧ p.body = [] ∧ p.path = "/-/v1/search" ∧ p.spec = none ∧ p.options = 1 := by
  exact ⟨rfl,rfl,rfl,rfl,rfl⟩

theorem selector (keys : List String) (sort : String) (detail : Bool) :
    Stream.streaming (request keys sort detail).reply.text = some (.search detail) := by
  cases detail <;> rfl

theorem delivery (keys : List String) (sort : String) (detail matchesFirst : Bool) (n : Nat) :
    (Stream.action (request keys sort detail).reply matchesFirst n).delivers = true ↔
      matchesFirst = true ∧ n = 2 := by
  simp [Stream.emit_iff,request]

theorem accepted (args : List Json) (sort : String) (detail : Bool) (reply : Json) :
    plan (.arr [.arr args,.str sort,.bool detail]) = .ok reply ↔
      (∀ arg ∈ args, arg.string?.isSome = true) ∧
        (request (args.filterMap Json.string?) sort detail).json = reply := by
  simp only [plan, List.all_eq_true]
  split
  · rename_i ok
    exact ⟨fun h => ⟨ok,Except.ok.inj h⟩,fun h => congrArg Except.ok h.2⟩
  · rename_i fail
    exact ⟨fun h => by contradiction, fun h => (fail h.1).elim⟩

end Vnpm.Api.Search
