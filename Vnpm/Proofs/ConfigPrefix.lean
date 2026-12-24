import Vnpm.Proofs.Relative
import Vnpm.Config.Input

namespace Vnpm.Config.Path

theorem rooted_stage (parts stack : List String) :
    parts.foldl (stagePush true) stack = parts.foldl push stack := by
  simp [show stagePush true = push by funext s p; simp [stagePush]]

def stageParts (stack : List String) : Prop := ∀ s ∈ stack, s ≠ "" ∧ s ≠ "."

theorem stageParts_step (stack : List String) (valid : stageParts stack) (p : String) :
    stageParts (stagePush false stack p) := by
  unfold stagePush
  split
  · exact List.forall_mem_cons.mpr ⟨by decide,valid⟩
  unfold push
  split
  · exact valid
  split
  · exact fun x h => valid x (List.mem_of_mem_tail h)
  · rename_i ordinary _
    simp at ordinary
    exact List.forall_mem_cons.mpr ⟨ordinary,valid⟩

theorem stage_step (stack base : List String) (p : String) (valid : stageParts stack) :
    (stagePush false stack p).reverse.foldl push base =
      push (stack.reverse.foldl push base) p := by
  by_cases up : p = ".."
  · subst p
    cases stack with
    | nil => rfl
    | cons x stack =>
      obtain ⟨ne,dot⟩ := valid x (by simp)
      by_cases eq : x = ".."
      · subst x
        simp [stagePush]
      · simp [stagePush, push, eq, ne, dot]
  · by_cases empty : p = "" ∨ p = "."
    · rcases empty with rfl | rfl <;> simp [stagePush,push]
    · simp [stagePush, push, up, empty]

/-- Replaying the reduced relative path from an arbitrary working
    directory has the same effect as processing all segments there. -/
theorem stage_replay (parts stack base : List String) (valid : stageParts stack) :
    (parts.foldl (stagePush false) stack).reverse.foldl push base =
      parts.foldl push (stack.reverse.foldl push base) := by
  induction parts generalizing stack with
  | nil => rfl
  | cons p rest ih =>
    rw [List.foldl_cons, ih _ (stageParts_step stack valid p), stage_step _ _ _ valid, List.foldl_cons]

theorem stage_relative (parts base : List String) :
    (parts.foldl (stagePush false) []).reverse.foldl push base = parts.foldl push base := by
  exact stage_replay parts [] base (by simp [stageParts])

theorem field_rooted (cwd home value : String) (windows : Bool) :
    (resolveField cwd home value windows).startsWith '/' := by
  unfold resolveField
  split <;> rw [absolute, String.startsWith_char_eq_head?, String.toList_append] <;> rfl

theorem field_normalized (cwd home value : String) (windows : Bool) :
    absolute "/" (resolveField cwd home value windows) = resolveField cwd home value windows := by
  unfold resolveField
  split <;> exact absolute_normalized _ _

end Vnpm.Config.Path

namespace Vnpm.Config

theorem PrefixSource.dest_iff (supplied windows staged : Bool) :
    choose supplied windows staged = .dest ↔
      supplied = false ∧ windows = false ∧ staged = true := by
  cases supplied <;> cases windows <;> cases staged <;> decide

theorem Context.rawPrefix_override (ctx : Context) (windows : Bool) (s : String)
    (found : ctx.env.lookup "PREFIX" = some s) (nonempty : s.isEmpty = false) :
    ctx.rawPrefix windows = s := by
  simp [rawPrefix, found, nonempty, PrefixSource.choose]

theorem Context.rawPrefix_windows (ctx : Context)
    (empty : ((ctx.env.lookup "PREFIX").getD "").isEmpty = true) :
    ctx.rawPrefix true = Path.parent ctx.nodeExe := by
  simp [rawPrefix, empty, PrefixSource.choose]

theorem Context.rawPrefix_staged (ctx : Context) (dest : String)
    (empty : ((ctx.env.lookup "PREFIX").getD "").isEmpty = true)
    (found : ctx.env.lookup "DESTDIR" = some dest) (nonempty : dest.isEmpty = false) :
    ctx.rawPrefix false = Path.staged dest (Path.parent (Path.parent ctx.nodeExe)) := by
  simp [rawPrefix, empty, found, nonempty, PrefixSource.choose]

theorem Context.rawPrefix_unstaged (ctx : Context)
    (empty : ((ctx.env.lookup "PREFIX").getD "").isEmpty = true)
    (absent : ((ctx.env.lookup "DESTDIR").getD "").isEmpty = true) :
    ctx.rawPrefix false = Path.parent (Path.parent ctx.nodeExe) := by
  simp [rawPrefix, empty, absent, PrefixSource.choose]

theorem Context.prefix_normalized (ctx : Context) (windows : Bool) :
    Path.absolute "/" (ctx.prefixFor windows) = ctx.prefixFor windows :=
  Path.field_normalized ..

theorem Context.prefix_rooted (ctx : Context) (windows : Bool) :
    (ctx.prefixFor windows).startsWith '/' :=
  Path.field_rooted ..

end Vnpm.Config
