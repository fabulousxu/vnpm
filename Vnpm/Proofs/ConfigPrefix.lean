import Vnpm.Proofs.Relative
import Vnpm.Config.Input

namespace Vnpm.Config.Path

theorem remove_component (leaf rest : List Char) (valid : '/' ∉ leaf) :
    (leaf ++ rest).dropWhile (· != '/') = rest.dropWhile (· != '/') := by
  induction leaf with
  | nil => simp
  | cons c cs ih =>
    simp only [List.mem_cons,not_or] at valid
    rw [List.cons_append,List.dropWhile_cons_of_pos (by simp [Ne.symm valid.1])]
    exact ih valid.2

theorem trim_separators (leaf rest : List Char) (n : Nat) (valid : '/' ∉ leaf) (ne : leaf ≠ []) :
    (List.replicate n '/' ++ (leaf ++ rest)).dropWhile (· == '/') = leaf ++ rest := by
  cases leaf with
  | nil => contradiction
  | cons c cs =>
    have different : c ≠ '/' := by rintro rfl; simp at valid
    rw [List.dropWhile_append,List.dropWhile_replicate,List.cons_append]
    simp [different]

theorem dirname_component (parent leaf : String) (n : Nat)
    (valid : '/' ∉ leaf.toList) (ne : leaf ≠ "") :
    dirname (parent ++ "/" ++ leaf ++ String.ofList (List.replicate n '/')) =
      if parent = "" then "/" else if parent = "/" then "//" else parent := by
  have leafValid : '/' ∉ leaf.toList.reverse := by simpa using valid
  have leafNe : leaf.toList.reverse ≠ [] := by simpa using ne
  unfold dirname
  simp only [String.toList_append,String.toList_ofList,List.reverse_append,List.reverse_replicate,
    show "/".toList = ['/'] by rfl, List.reverse_singleton,List.singleton_append,
    trim_separators _ _ _ leafValid leafNe,remove_component _ _ leafValid]
  rw [List.dropWhile_cons_of_neg (by decide)]
  have restore : String.ofList parent.toList.reverse.reverse = parent := by simp
  generalize parent.toList.reverse = parts at *
  rw [← restore]
  have empty : String.ofList parts.reverse = "" ↔ parts = [] := by
    rw [← String.toList_inj,String.toList_ofList]
    exact List.reverse_eq_nil_iff
  have root : String.ofList parts.reverse = "/" ↔ parts = ['/'] := by
    rw [← String.toList_inj,String.toList_ofList,← List.reverse_inj,List.reverse_reverse]
    rfl
  simp only [empty,root]
  cases parts with
  | nil => rfl
  | cons c cs =>
    cases cs with
    | nil =>
      by_cases slash : c = '/'
      · subst c
        rfl
      · simp [slash]
    | cons d ds => simp

theorem dirname_leaf (leaf : String) (n : Nat) (valid : '/' ∉ leaf.toList) (ne : leaf ≠ "") :
    dirname (leaf ++ String.ofList (List.replicate n '/')) = "." := by
  have leafValid : '/' ∉ leaf.toList.reverse := by simpa using valid
  have leafNe : leaf.toList.reverse ≠ [] := by simpa using ne
  have raw : (leaf ++ String.ofList (List.replicate n '/')).startsWith "/" = false := by
    cases h : leaf.toList with
    | nil => simp [ne] at h
    | cons x xs =>
      have diff : '/' ≠ x := by rintro rfl; simp [h] at valid
      simp [h,diff]
  unfold dirname
  simp only [raw,String.toList_append,String.toList_ofList,List.reverse_append,List.reverse_replicate]
  have stripped := trim_separators _ [] n leafValid leafNe
  have skipped := remove_component _ [] leafValid
  simp only [List.append_nil] at stripped skipped
  rw [stripped,skipped]
  rfl

theorem dirname_root (n : Nat) :
    dirname (String.ofList (List.replicate (n+1) '/')) = "/" := by
  have root : (String.ofList (List.replicate (n+1) '/')).startsWith "/" := by
    simp [List.replicate_succ]
  unfold dirname
  simp [root]

theorem dirname_nonempty (path : String) : dirname path ≠ "" := by
  dsimp only [dirname]
  generalize (path.toList.reverse.dropWhile (· == '/')).dropWhile (· != '/') = parts
  cases path.startsWith "/" <;> split <;> simp_all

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
    ctx.rawPrefix true = Path.dirname ctx.nodeExe := by
  simp [rawPrefix, empty, PrefixSource.choose]

theorem Context.rawPrefix_staged (ctx : Context) (dest : String)
    (empty : ((ctx.env.lookup "PREFIX").getD "").isEmpty = true)
    (found : ctx.env.lookup "DESTDIR" = some dest) (nonempty : dest.isEmpty = false) :
    ctx.rawPrefix false = Path.staged dest (Path.dirname (Path.dirname ctx.nodeExe)) := by
  simp [rawPrefix, empty, found, nonempty, PrefixSource.choose]

theorem Context.rawPrefix_unstaged (ctx : Context)
    (empty : ((ctx.env.lookup "PREFIX").getD "").isEmpty = true)
    (absent : ((ctx.env.lookup "DESTDIR").getD "").isEmpty = true) :
    ctx.rawPrefix false = Path.dirname (Path.dirname ctx.nodeExe) := by
  simp [rawPrefix, empty, absent, PrefixSource.choose]

theorem Context.prefix_normalized (ctx : Context) (windows : Bool) :
    Path.absolute "/" (ctx.prefixFor windows) = ctx.prefixFor windows :=
  Path.field_normalized ..

theorem Context.prefix_rooted (ctx : Context) (windows : Bool) :
    (ctx.prefixFor windows).startsWith '/' :=
  Path.field_rooted ..

end Vnpm.Config
