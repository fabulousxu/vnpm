import Vnpm.Config.Url

namespace Vnpm.Config.Url

theorem accepted_port (scheme text : String) (n : Nat) :
    portText scheme n = some text ↔ n ≤ 65535 ∧
      text = (if defaultPort scheme = some n then "" else ":" ++ toString n) := by
  by_cases h : n ≤ 65535 <;> simp [portText, guard, h, failure]
  exact eq_comm

theorem omitted_port (scheme : String) (n : Nat) :
    portText scheme n = some "" ↔ n ≤ 65535 ∧ defaultPort scheme = some n := by
  rw [accepted_port]
  split <;> simp_all

theorem nondefault_port (scheme : String) (n : Nat)
    (range : n ≤ 65535) (diff : defaultPort scheme ≠ some n) :
    portText scheme n = some (":" ++ toString n) := by
  simp [accepted_port, range, diff]

namespace IPv4

theorem pack_bound (xs : List Nat) (n : Nat) (ok : pack xs = some n) :
    1 ≤ xs.length ∧ xs.length ≤ 4 ∧ n < 4294967296 := by
  match xs with
  | [] | _::_::_::_::_::_ => contradiction
  | [_] | [_,_] | [_,_,_] | [_,_,_,_] =>
    simp only [pack] at ok
    split at ok <;> simp at ok <;> simp <;> omega

theorem octet_bound (n : Nat) (bounded : n < 4294967296) :
    (octets n).length = 4 ∧ ∀ v ∈ octets n, v < 256 := by
  simp [octets]
  omega

/-- Rendering a valid packed address as four octets loses no bits. -/
theorem pack_octets (n : Nat) (bounded : n < 4294967296) : pack (octets n) = some n := by
  simp only [pack, octets]
  split <;> simp <;> omega

theorem pack_dotted (a b c d n : Nat) (ok : pack [a,b,c,d] = some n) :
    octets n = [a,b,c,d] := by
  simp only [pack] at ok
  split at ok <;> simp at ok
  simp [octets]
  omega

end IPv4

namespace IPv6

theorem expand_iff (a b out : List Nat) :
    expand a b = some out ↔ a.length + b.length < 8 ∧
      out = a ++ List.replicate (8 - (a.length + b.length)) 0 ++ b := by
  by_cases h : a.length + b.length < 8 <;> simp [expand, h, guard, failure, eq_comm]

theorem expanded_length {a b xs : List Nat} (ok : expand a b = some xs) :
    xs.length = 8 := by
  obtain ⟨h,rfl⟩ := (expand_iff a b xs).mp ok
  simp
  omega

theorem parsed_length {raw : String} {xs : List Nat} (ok : parse raw = some xs) :
    xs.length = 8 := by
  unfold parse at ok
  split at ok
  · rename_i plain _
    cases e : groups plain true with
    | none => simp [e] at ok
    | some ns =>
      by_cases h : ns.length = 8 <;> simp [guard, e, h, failure] at ok
      exact ok ▸ h
  · rename_i left right _
    cases ea : groups left false with
    | none => simp [ea] at ok
    | some a =>
      cases eb : groups right true with
      | none => simp [ea, eb] at ok
      | some b =>
        simp [ea,eb] at ok
        exact expanded_length ok
  · contradiction

theorem zeros_bound (xs : List Nat) : zeros xs ≤ xs.length := by
  unfold zeros
  induction xs with
  | nil => simp
  | cons x xs ih => cases x <;> simp [List.takeWhile] <;> omega

/-- Every candidate after the chosen run can be at most as long.
    Every earlier candidate must be strictly shorter. -/
theorem longest_spec (xs : List Nat) :
    (longest xs).1 ≤ xs.length ∧ (longest xs).2 = zeros (xs.drop (longest xs).1) ∧
    ∀ i, zeros (xs.drop i) ≤ (longest xs).2 ∧
      (i < (longest xs).1 → zeros (xs.drop i) < (longest xs).2) := by
  induction xs with
  | nil => simp [longest, zeros]
  | cons x xs ih =>
    obtain ⟨bounded, actual, best⟩ := ih
    rw [longest]
    dsimp only
    split
    · refine ⟨by simp; omega, by simp [actual], ?_⟩
      intro i
      cases i with
      | zero => simp; omega
      | succ i => simpa using best i
    · refine ⟨by simp, by simp, ?_⟩
      intro i
      cases i with
      | zero => simp
      | succ i =>
        have h := (best i).1
        simp
        omega

theorem longest_bound (xs : List Nat) :
    (longest xs).1 + (longest xs).2 ≤ xs.length := by
  obtain ⟨bound, actual, _⟩ := longest_spec xs
  have h := zeros_bound (xs.drop (longest xs).1)
  rw [List.length_drop] at h
  omega

end IPv6

/-- A drive at the bottom of the file path stack cannot be removed
    by a parent segment, including an encoded form of "..". -/
theorem file_step_anchor (root part : String) (stack : List String)
    (disk : drive root = true) (bottom : stack.getLast? = some root) :
    (fileStep stack part).getLast? = some root := by
  match stack with
  | [] => contradiction
  | [x] =>
    simp at bottom
    subst x
    unfold fileStep
    split <;> simp [disk]
  | x :: y :: xs =>
    rw [List.getLast?_cons_cons] at bottom
    unfold fileStep
    split <;> simp [List.getLast?_cons_cons, bottom]

theorem file_path_anchor (root : String) (stack parts : List String)
    (disk : drive root = true) (bottom : stack.getLast? = some root) :
    (parts.foldl fileStep stack).getLast? = some root := by
  induction parts generalizing stack with
  | nil => exact bottom
  | cons part rest ih => exact ih _ (file_step_anchor root part stack disk bottom)

theorem host_port_rejected {scheme raw : String}
    (invalid : hostPort scheme ((raw.splitOn "@").getLast?.getD "") = none) :
    authority scheme raw = none := by
  simp [authority, invalid]

theorem url_components {s scheme after main path : String} {hash search : Option String}
    (first : cut (trimControl s) ':' = (scheme, some after))
    (valid : scheme.toList.head?.any Char.isAlpha &&
      scheme.toList.all (fun c => c.isAlphanum || "+-.".contains c))
    (second : cut after '#' = (main,hash)) (third : cut main '?' = (path,search)) :
    option s = (hierarchy scheme.toLower path).map (fun base =>
      scheme.toLower ++ ":" ++ base ++ query (special scheme.toLower) search ++ fragment hash) := by
  simp only [option, first, second, third, guard, valid, ite_true]
  cases hierarchy scheme.toLower path <;> simp

theorem checked_input {key raw : String} (member : key ∈ urlKeys) (nonempty : raw ≠ "") :
    checkedUrl? key (.text raw) = (option raw).map Value.text := by
  cases h : option raw <;> simp [checkedUrl?, member, nonempty, h]

theorem other_option {key : String} (absent : key ∉ urlKeys) (v : Value) :
    checkedUrl? key v = some v := by
  simp [checkedUrl?, absent]

end Vnpm.Config.Url
