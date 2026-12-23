import Vnpm.Lockfile.Yarn

namespace Vnpm.Lockfile.Yarn

theorem index_fold (index : Std.HashMap String Nat) (keys : List String) (pos : Nat) (k : String) :
    (keys.foldl (fun a s => a.insert s pos) index)[k]? =
      if k ∈ keys then some pos else index[k]? := by
  induction keys generalizing index with
  | nil => simp
  | cons x xs ih =>
    rw [List.foldl_cons, ih, Std.HashMap.getElem?_insert]
    simp
    grind

theorem pushed (t : Table) (e : Entry) (k : String) (member : k ∈ e.specs) :
    (t.push e).lookup k = some e.data := by
  simp [Table.push,Table.lookup,index_fold,member]

theorem stop_at_failure (s : Reader) (r : Row) (rest : List Row) (bad : s.step r.event = none) :
    (s.consume (r :: rest)).error = some r.source ∧
      ∀ k, (s.consume (r :: rest)).lookup k = s.finish.lookup k := by
  simp [Reader.consume,bad,Table.lookup]

theorem consumed_prefix (s next : Reader) (rows rest : List Row)
    (ok : rows.foldlM (fun st r => st.step r.event) s = some next) :
    s.consume (rows ++ rest) = next.consume rest := by
  induction rows generalizing s with
  | nil => simp [List.foldlM] at ok; rw [ok]; rfl
  | cons r rows ih =>
    cases h : s.step r.event <;> simp [List.foldlM_cons,h] at ok
    simp [Reader.consume,h,ih _ ok]

theorem invalid_row (s : Reader) : s.step .invalid = none := by
  cases s with
  | mk out block key => cases block <;> rfl

theorem missing_entry (s : Reader) (empty : s.block = none) (nested : Bool) (raw : String) :
    s.step (.assignment nested raw) = none := by
  simp [Reader.step, empty]

theorem clear_section (s : Reader) (raw : String) :
    ∃ next, s.step (.header raw) = some next ∧ next.section? = none ∧
      (∀ k ∈ split raw true, next.finish.lookup k = some (.obj [])) := by
  refine ⟨_,rfl,rfl,?_⟩
  intro k mem
  apply pushed
  simpa using mem

private def width (n : Nat) (c : Char) := n + if c.toNat < 0x10000 then 1 else 2

theorem width_acc (n : Nat) (cs : List Char) :
    cs.foldl width n = n + cs.foldl width 0 := by
  induction cs generalizing n with
  | nil => simp
  | cons c cs ih =>
    rw [List.foldl_cons,List.foldl_cons,ih (width n c),ih (width 0 c)]
    simp [width,Nat.add_assoc]

theorem utf16_append (a b : String) :
    Utf16.length (a ++ b) = Utf16.length a + Utf16.length b := by
  unfold Utf16.length
  rw [String.toList_append,List.foldl_append]
  exact width_acc _ _

theorem row_offset (start number : Nat) (raw : String) :
    let body := (raw.dropSuffix "\r").toString
    let text := (body.takeEndWhile (· != '\r')).toString
    (row start number raw).source.position + Utf16.length text = start + Utf16.length body := by
  intro body text
  let pat := fun c : Char => c != '\r'
  have h := congrArg Utf16.length (String.dropEndWhile_append_takeEndWhile (s := body) (pat := pat))
  rw [utf16_append] at h
  change Utf16.length _ + Utf16.length text = Utf16.length body at h
  change start + (Utf16.length body - Utf16.length text) + Utf16.length text = _
  omega

end Vnpm.Lockfile.Yarn
