import Vnpm.Config.Input

namespace Vnpm.Config.Interpolation

/-- Full grammar after an opening: a nonempty name, the optional
    modifier, a closing brace and a suffix left for the next scan. -/
def Field.recognizes (field : Field) (body : List Char) : Prop :=
  field.name ≠ [] ∧
    (∀ c ∈ field.name, c ≠ '$' ∧ c ≠ '{' ∧ c ≠ '?' ∧ c ≠ '}') ∧
    body = field.name ++ (if field.optional then ['?','}'] else ['}']) ++ field.rest

theorem allowed_iff (c : Char) :
    allowed c = true ↔ c ≠ '$' ∧ c ≠ '{' ∧ c ≠ '?' ∧ c ≠ '}' := by
  simp [allowed, and_assoc]

theorem recognized {body : List Char} {field : Field}
    (ok : readField body = some field) : field.recognizes body := by
  have chars : ∀ c ∈ body.takeWhile allowed, c ≠ '$' ∧ c ≠ '{' ∧ c ≠ '?' ∧ c ≠ '}' :=
    fun c h => (allowed_iff c).mp (List.all_eq_true.mp (List.all_takeWhile (l := body)) c h)
  have parts : body.takeWhile allowed ++ body.dropWhile allowed = body :=
    List.takeWhile_append_dropWhile
  simp only [readField] at ok
  split at ok
  · contradiction
  · rename_i nonempty
    have ne : body.takeWhile allowed ≠ [] := by simpa using nonempty
    split at ok <;> try contradiction
    all_goals
      rename_i tail eq
      cases ok
      rw [eq] at parts
      refine ⟨ne, chars, ?_⟩
      simpa using parts.symm

theorem read_iff (field : Field) (body : List Char) :
    readField body = some field ↔ field.recognizes body := by
  refine ⟨recognized, ?_⟩
  rcases field with ⟨name,optional,rest⟩
  rintro ⟨ne, chars, rfl⟩
  have valid : ∀ c ∈ name, allowed c = true := fun c h => (allowed_iff c).mpr (chars c h)
  change name ≠ [] at ne
  cases optional <;> simp [readField, List.takeWhile_append_of_pos valid,
    List.dropWhile_append_of_pos valid, ne, allowed]

theorem invalid_iff (body : List Char) :
    readField body = none ↔ ∀ field : Field, ¬ field.recognizes body := by
  simp only [← read_iff]
  cases readField body <;> simp

/-- A literal run contains no unprocessed opening delimiter. -/
def Plain : List Char → Prop
  | [] => True
  | c :: cs => ¬(c = '$' ∧ cs.head? = some '{') ∧ Plain cs

theorem plain_no_dollar {xs : List Char} (h : '$' ∉ xs) : Plain xs := by
  induction xs with
  | nil => trivial
  | cons x xs ih =>
    exact ⟨fun bad => h (by simp [bad.1]), ih (fun m => h (List.mem_cons_of_mem x m))⟩

theorem plain_snoc {xs : List Char} {c : Char} (h : Plain xs)
    (safe : ¬ (xs.getLast? = some '$' ∧ c = '{')) : Plain (xs ++ [c]) := by
  induction xs with
  | nil => simp [Plain]
  | cons x xs ih =>
    cases xs with
    | nil => simpa [Plain] using safe
    | cons y ys =>
      rw [Plain] at h
      exact ⟨h.1, ih h.2 (by simpa using safe)⟩

/-- The first delimiter is either rejected as literal or introduces
    a complete field. n counts the maximal adjacent run of backslashes. -/
inductive Plan : List Char → List Part → Prop
  | last {pre : List Char} (plain : Plain pre) :
      Plan pre [.text (String.ofList pre)]
  | rejected {pre body : List Char} {parts : List Part} (plain : Plain pre)
      (invalid : ∀ f : Field, ¬ f.recognizes body) (next : Plan body parts) :
      Plan (pre ++ '$' :: '{' :: body) (.text (String.ofList pre ++ "${") :: parts)
  | field {pre stem body : List Char} {n : Nat} {f : Field} {parts : List Part}
      (plain : Plain pre) (slashes : pre = stem ++ List.replicate n '\\')
      (maximal : stem.getLast? ≠ some '\\') (valid : f.recognizes body)
      (next : Plan f.rest parts) :
      Plan (pre ++ '$' :: '{' :: body)
        (.text (String.ofList (stem ++ List.replicate (n / 2) '\\')) ::
          reference (String.ofList f.name) f.optional n :: parts)

theorem trailing_slashes (rev : List Char) :
    let n := (rev.takeWhile (· == '\\')).length
    let stem := (rev.dropWhile (· == '\\')).reverse
    rev.reverse = stem ++ List.replicate n '\\' ∧ stem.getLast? ≠ some '\\' ∧
    (rev.drop ((n+1)/2)).reverse = stem ++ List.replicate (n/2) '\\' := by
  let n := (rev.takeWhile (· == '\\')).length
  let back := rev.dropWhile (· == '\\')
  have copies : rev.takeWhile (· == '\\') = List.replicate n '\\' := by
    refine List.eq_replicate_iff.mpr ⟨rfl, fun c h => ?_⟩
    exact beq_iff_eq.mp (List.all_eq_true.mp (List.all_takeWhile (l := rev)) c h)
  have split : rev = List.replicate n '\\' ++ back := by
    rw [← copies]
    exact List.takeWhile_append_dropWhile.symm
  refine ⟨?_, ?_, ?_⟩
  · simpa only [List.reverse_append, List.reverse_replicate] using congrArg List.reverse split
  · rw [List.getLast?_reverse]
    intro bad
    have h := List.head?_dropWhile_not (· == '\\') rev
    simp [bad] at h
  · change (rev.drop ((n+1)/2)).reverse = back.reverse ++ List.replicate (n/2) '\\'
    have le : (n+1)/2 ≤ (List.replicate n '\\').length := by simp; omega
    rw [split, List.drop_append_of_le_length le, List.drop_replicate,
      List.reverse_append, List.reverse_replicate, show n - (n+1)/2 = n/2 by omega]

theorem scan_plan (input rev : List Char) (out : Array Part)
    (plain : Plain rev.reverse)
    (boundary : ¬(rev.head? = some '$' ∧ input.head? = some '{')) :
    ∃ parts, (scan input rev out).toList = out.toList ++ parts ∧ Plan (rev.reverse ++ input) parts := by
  cases input with
  | nil =>
    refine ⟨[.text (String.ofList rev.reverse)], ?_, ?_⟩
    · rw [scan,Array.toList_push]
    · rw [List.append_nil]
      exact .last plain
  | cons c rest =>
    rw [scan]
    split
    · rename_i opening
      simp at opening
      rcases opening with ⟨rfl, first⟩
      cases rest with
      | nil => contradiction
      | cons head body =>
        simp at first
        subst head
        simp only [List.tail_cons]
        cases ok : readField body with
        | none =>
          let part := Part.text (String.ofList rev.reverse ++ "${")
          obtain ⟨tail,eq,more⟩ := scan_plan body [] (out.push part) (by trivial) (by simp)
          refine ⟨part :: tail, ?_, Plan.rejected plain ((invalid_iff _).mp ok) more⟩
          rw [eq, Array.toList_push, List.append_assoc]
          rfl
        | some f =>
          obtain ⟨tail,eq,more⟩ := scan_plan f.rest [] (emit rev f out) (by trivial) (by simp)
          obtain ⟨slashes,last,left⟩ := trailing_slashes rev
          refine ⟨_, ?_, Plan.field plain slashes last (recognized ok) more⟩
          rw [eq]
          simp only [emit, left, Array.toList_push, List.append_assoc, List.singleton_append]
          rfl
    · rename_i ordinary
      have next : Plain (c :: rev).reverse := by
        rw [List.reverse_cons]
        apply plain_snoc plain
        simpa using boundary
      have edge : ¬((c::rev).head? = some '$' ∧ rest.head? = some '{') := by
        simpa using ordinary
      obtain ⟨parts,eq,more⟩ := scan_plan rest (c::rev) out next edge
      exact ⟨parts,eq,by simpa using more⟩
termination_by input.length
decreasing_by
  all_goals try have smaller := read_shorter ok
  all_goals simp_all only [List.length_cons]
  all_goals omega

theorem split_plan (s : String) : Plan s.toList (split s).toList := by
  rw [split]
  split
  · obtain ⟨parts,eq,plan⟩ := scan_plan s.toList [] #[] (by trivial) (by simp)
    rw [eq]
    exact plan
  · rename_i literal
    have absent : '$' ∉ s.toList := by simpa [String.contains_char_eq] using literal
    simpa using Plan.last (plain_no_dollar absent)

theorem scan_plain (pre rest rev : List Char) (out : Array Part)
    (plain : Plain pre) (boundary : rest.head? ≠ some '{') :
    scan (pre ++ rest) rev out = scan rest (pre.reverse ++ rev) out := by
  induction pre generalizing rev with
  | nil => rfl
  | cons c pre ih =>
    rw [Plain] at plain
    have ordinary : ¬(c == '$' && (pre ++ rest).head? == some '{') = true := by
      cases pre with
      | nil => simp [boundary]
      | cons x xs => simpa using plain.1
    rw [List.cons_append, scan, ite_eq_right ordinary, ih _ plain.2]
    simp

theorem scan_rejected (rev body : List Char) (out : Array Part)
    (bad : readField body = none) :
    scan ('$' :: '{' :: body) rev out =
      scan body [] (out.push (.text (String.ofList rev.reverse ++ "${"))) := by
  rw [scan]
  simp only [List.head?_cons, beq_self_eq_true, Bool.and_true, ↓reduceIte, List.tail_cons]
  split
  · rename_i h
    rw [bad] at h
    contradiction
  · rfl

theorem scan_field (rev body : List Char) (out : Array Part) (f : Field)
    (ok : readField body = some f) :
    scan ('$' :: '{' :: body) rev out = scan f.rest [] (emit rev f out) := by
  rw [scan]
  simp only [List.head?_cons, beq_self_eq_true, Bool.and_true, ↓reduceIte, List.tail_cons]
  split
  · rename_i h
    rw [ok] at h
    cases h
    rfl
  · rename_i h
    rw [ok] at h
    contradiction

theorem emit_exact (stem : List Char) (n : Nat) (out : Array Part) (f : Field)
    (endRun : stem.getLast? ≠ some '\\') :
    emit (stem ++ List.replicate n '\\').reverse f out =
      (out.push (.text (String.ofList (stem ++ List.replicate (n/2) '\\')))).push
        (reference (String.ofList f.name) f.optional n) := by
  have noSlash : stem.reverse.takeWhile (· == '\\') = [] := by
    have ne : stem.reverse.head? ≠ some '\\' := by simpa using endRun
    cases h : stem.reverse with
    | nil => rfl
    | cons x xs =>
      rw [h] at ne
      simp at ne
      simp [ne]
  have yes : ∀ c ∈ List.replicate n '\\', (c == '\\') = true :=
    fun c h => beq_iff_eq.mpr (List.mem_replicate.mp h).2
  have le : (n+1)/2 ≤ (List.replicate n '\\').length := by simp; omega
  simp only [emit, List.reverse_append, List.reverse_replicate, List.takeWhile_append_of_pos yes,
    noSlash, List.append_nil, List.length_replicate, List.drop_append_of_le_length le,
    List.drop_replicate, List.reverse_reverse, show n - (n+1)/2 = n/2 by omega]

theorem Plan.complete {source : List Char} {parts : List Part} (h : Plan source parts)
    (out : Array Part) : (scan source [] out).toList = out.toList ++ parts := by
  induction h generalizing out with
  | @last pre plain =>
    have move := scan_plain pre [] [] out plain (by simp)
    rw [List.append_nil, List.append_nil] at move
    rw [move, scan, List.reverse_reverse, Array.toList_push]
  | rejected plain invalid _ ih =>
    rw [scan_plain _ _ _ _ plain (by simp), List.append_nil,
      scan_rejected _ _ _ ((invalid_iff _).mpr invalid), List.reverse_reverse, ih,
      Array.toList_push, List.append_assoc]
    rfl
  | field plain slashes maximal valid _ ih =>
    rw [scan_plain _ _ _ _ plain (by simp), List.append_nil,
      scan_field _ _ _ _ ((read_iff _ _).mpr valid), slashes, emit_exact _ _ _ _ maximal,
      ih, Array.toList_push,Array.toList_push, List.append_assoc,List.append_assoc]
    rfl

theorem Plan.unique {source : List Char} {a b : List Part}
    (left : Plan source a) (right : Plan source b) : a = b :=
  List.append_cancel_left ((left.complete #[]).symm.trans (right.complete #[]))

theorem split_iff (s : String) (parts : List Part) :
    (split s).toList = parts ↔ Plan s.toList parts := by
  constructor
  · rintro rfl
    exact split_plan s
  · exact (split_plan s).unique

/-- Output of a single complete field as specified by env-replace.js.
    A supplied value is inserted literally, without invoking Render on it. -/
def Field.output (env : Environment) (n : Nat) (f : Field) : String :=
  let name := String.ofList f.name
  if n % 2 == 1 then "${" ++ name ++ (if f.optional then "?" else "") ++ "}"
  else match env.lookup name with
    | some value => value
    | none => if f.optional then "" else "${" ++ name ++ "}"

inductive Render (env : Environment) : List Char → String → Prop
  | last {pre : List Char} (plain : Plain pre) : Render env pre (String.ofList pre)
  | rejected {pre body : List Char} {suffix : String} (plain : Plain pre)
      (invalid : ∀ f : Field, ¬ f.recognizes body) (next : Render env body suffix) :
      Render env (pre ++ '$' :: '{' :: body) (String.ofList pre ++ "${" ++ suffix)
  | field {pre stem body : List Char} {n : Nat} {f : Field} {suffix : String}
      (plain : Plain pre) (slashes : pre = stem ++ List.replicate n '\\')
      (maximal : stem.getLast? ≠ some '\\') (valid : f.recognizes body)
      (next : Render env f.rest suffix) :
      Render env (pre ++ '$' :: '{' :: body)
        (String.ofList (stem ++ List.replicate (n / 2) '\\') ++ f.output env n ++ suffix)

theorem field_output (env : Environment) (n : Nat) (f : Field) :
    expand env (reference (String.ofList f.name) f.optional n) = f.output env n := by
  by_cases odd : n % 2 = 1
  · simp [expand,reference,Field.output,odd]
  · cases val : env.lookup (String.ofList f.name) <;> cases opt : f.optional <;>
      simp [expand,reference,Field.output,odd,val,opt]

theorem Plan.renders (env : Environment) {src : List Char} {ps : List Part} (h : Plan src ps) :
    Render env src (String.join (ps.map (expand env))) := by
  induction h with
  | last plain => simpa [expand] using (Render.last (env := env) plain)
  | rejected plain invalid _ ih =>
    simpa only [List.map_cons, String.join_cons, expand] using Render.rejected plain invalid ih
  | field plain slashes maximal valid _ ih =>
    simp only [List.map_cons, String.join_cons, field_output]
    simpa only [String.append_assoc, expand] using Render.field plain slashes maximal valid ih

theorem Render.plan {env : Environment} {src : List Char} {output : String}
    (h : Render env src output) :
    ∃ ps, Plan src ps ∧ String.join (ps.map (expand env)) = output := by
  induction h with
  | last plain => exact ⟨_, Plan.last plain, by simp [expand]⟩
  | rejected plain invalid _ ih =>
    obtain ⟨ps,next,eq⟩ := ih
    exact ⟨_, Plan.rejected plain invalid next,
      by simp only [List.map_cons, String.join_cons, eq, expand]⟩
  | field plain slashes maximal valid _ ih =>
    obtain ⟨ps,next,eq⟩ := ih
    refine ⟨_, Plan.field plain slashes maximal valid next, ?_⟩
    simp only [List.map_cons, String.join_cons, eq, field_output, String.append_assoc]
    rfl

theorem interpolate_iff (env : Environment) (s output : String) :
    interpolate env s = output ↔ Render env s.toList output := by
  have fold (parts : List Part) (acc : String) :
      parts.foldl (fun str p => str ++ expand env p) acc =
        acc ++ String.join (parts.map (expand env)) := by
    induction parts generalizing acc with
    | nil => simp
    | cons p ps ih => rw [List.foldl_cons, ih, List.map_cons, String.join_cons, String.append_assoc]
  rw [interpolate, ← Array.foldl_toList, fold, String.empty_append]
  constructor
  · rintro rfl
    exact (split_plan s).renders env
  · intro h
    obtain ⟨ps,plan,eq⟩ := h.plan
    rw [(split_iff s ps).mpr plan, eq]

/-- Windows lookup succeeds exactly at the first name matching modulo
    ASCII case, independent of all later entries. -/
theorem windowsLookup_some_iff (env : Environment) (key value : String) :
    windowsLookup env key = some value ↔
      ∃ (name : String) (pre post : Environment), name.toLower = key.toLower ∧
        env = pre ++ (name,value) :: post ∧ ∀ p ∈ pre, p.1.toLower ≠ key.toLower := by
  simp [windowsLookup,Option.map_eq_some_iff,List.find?_eq_some_iff_append]

theorem windowsLookup_none_iff (env : Environment) (key : String) :
    windowsLookup env key = none ↔ ∀ p ∈ env, p.1.toLower ≠ key.toLower := by
  simp [windowsLookup,List.find?_eq_none]

/-- A whole-field reference resolves the unmodified value, or the
    original spelling (empty for optional fields) when absent. -/
theorem windowsField_reference (ctx : Context) (key : String) (optional : Bool)
    (ne : key ≠ "") (valid : ∀ c ∈ key.toList, allowed c = true) :
    ctx.windowsField ("${" ++ key ++ (if optional then "?}" else "}")) =
      WinPath.resolveField ctx.cwd ctx.home ctx.env
        ((windowsLookup ctx.env key).getD (if optional then "" else "${" ++ key ++ "}")) := by
  let f : Field := ⟨key.toList,optional,[]⟩
  let body := key.toList ++ (if optional then ['?','}'] else ['}'])
  have parsed : f.recognizes body :=
    ⟨by simpa [f] using ne, fun c h => (allowed_iff c).mp (valid c h), by simp [f,body]⟩
  have parts : (split ("${" ++ key ++ (if optional then "?}" else "}"))).toList =
      [.text "",reference key optional 0,.text ""] := by
    apply (split_iff _ _).mpr
    have h := Plan.field (pre := []) (stem := []) (n := 0) (by trivial) rfl
      (by simp) parsed (Plan.last (pre := []) (by trivial))
    cases optional <;> simpa [f,body] using h
  rw [Context.windowsField, ← Array.foldl_toList, parts]
  cases optional <;> simp [expandWindows,expand,reference]

theorem windowsField_first (ctx : Context) (key name value : String) (pre post : Environment)
    (ne : key ≠ "") (valid : ∀ c ∈ key.toList, allowed c = true)
    (env : ctx.env = pre ++ (name,value) :: post)
    (first : ∀ p ∈ pre, p.1.toLower ≠ key.toLower) (same : name.toLower = key.toLower) :
    ctx.windowsField ("${" ++ key ++ "}") = WinPath.resolveField ctx.cwd ctx.home ctx.env value := by
  have found := (windowsLookup_some_iff ctx.env key value).mpr ⟨name,pre,post,same,env,first⟩
  simpa [found] using windowsField_reference ctx key false ne valid

end Vnpm.Config.Interpolation
