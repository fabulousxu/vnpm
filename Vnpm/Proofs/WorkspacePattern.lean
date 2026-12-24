import Vnpm.Config.Workspaces
import Std.Data.HashMap.Lemmas

namespace Vnpm

deriving instance ReflBEq, LawfulBEq for Registry.NameClass.Item, Registry.NameClass.Bracket,
  Registry.NameSegment.Token, ExtGlob.Expr, Workspaces.Pattern.Part

end Vnpm

namespace Vnpm.Workspaces
namespace Pattern

theorem step_iff (states : List State) (name : String) (tail : State) :
    tail ∈ step states name ↔ ∃ s ∈ states, tail ∈ advance name s := by
  simp [step, List.mem_eraseDups]

theorem literal_steps (name expected : String) (rest : State) :
    advance name (.literal expected :: rest) = if expected = name then [rest] else [] := by
  simp [advance, advanceWith, Part.accepts]

theorem recursive_hidden {name : String} (h : name.startsWith ".") (rest : State) :
    advance name (.recursive :: rest) = advance name rest := by
  simp [advance, advanceWith, Part.accepts, visible, h]

theorem recursive_visible {name : String} (h : name.startsWith "." = false) (rest : State) :
    rest ∈ advance name (.recursive :: rest) ∧
      (.recursive :: rest) ∈ advance name (.recursive :: rest) := by
  simp [advance, advanceWith, Part.accepts, visible, h]

theorem no_resurrection (segments : List String) :
    segments.foldl step [] = [] := by
  induction segments with
  | nil => rfl
  | cons hd tl ih =>
    rw [List.foldl_cons]
    exact ih

theorem complete_iff (states : List State) (target : String) :
    full states target ↔ [] ∈ (split target).foldl step states ∨
      (target.endsWith "/" ∧ [] ∈ (split target).dropLast.foldl step states) := by
  simp [full]

end Pattern

theorem withdraw_next {previous later : String} (rest : List String) (positive : String)
    (matchesEarlier : Pattern.test previous positive) :
    withdraw (previous :: later :: rest) positive = later :: withdraw rest positive := by
  simp [withdraw,matchesEarlier,reinclude]

theorem virtual_iff (p : Patterns) (keys : List String) (path : String) :
    path ∈ p.virtual keys ↔
      (∃ rule ∈ p.positive, Pattern.test rule path) ∧ path ∈ keys ∧
      (∀ rule ∈ "**/node_modules/**" :: p.negative, Pattern.test rule path = false) := by
  simp only [Patterns.virtual, List.mem_eraseDups, List.mem_flatMap, List.mem_filter,
    Bool.not_eq_true', List.any_eq_false]
  grind

theorem virtual_excluded (p : Patterns) (keys : List String) {path rule : String}
    (declared : rule ∈ p.negative) (hit : Pattern.test rule path) :
    path ∉ p.virtual keys := by
  intro h
  have miss := (virtual_iff p keys path).mp h |>.2.2 rule (by simp [declared])
  simp [hit] at miss

theorem byName_last (prior : List (String × String)) (name path : String) :
    (name,path) ∈ byName (prior ++ [(name,path)]) := by
  apply List.mem_filterMap.mpr
  refine ⟨name, List.mem_eraseDups.mpr (by simp), ?_⟩
  simp [Std.HashMap.ofList_eq_insertMany_empty, Std.HashMap.insertMany_append,
    Std.HashMap.insertMany_cons]

theorem byName_functional {rows : List (String × String)} {name a b : String}
    (left : (name,a) ∈ byName rows) (right : (name,b) ∈ byName rows) :
    a = b := by
  simp only [byName, List.mem_filterMap, Option.map_eq_some_iff, Prod.mk.injEq] at left right
  grind

end Vnpm.Workspaces
