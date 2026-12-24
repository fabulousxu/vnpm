import Vnpm.Archive.PackageOrder
import Vnpm.Archive.Contents

namespace Vnpm.Archive.PackageOrder

theorem archive_bounds (n a b c : Nat) (rank : Rank) :
    decode .archive n [a,b,c] = some rank ↔
      a < n ∧ b < n ∧ c < n ∧ rank = ⟨a,b,c⟩ := by
  simp [decode]
  grind

theorem report_bounds (n a b c : Nat) (rank : Rank) :
    decode .report n [a,b,c] = some rank ↔
      a < 2 ∧ b = 0 ∧ c < n ∧ rank = ⟨a,b,c⟩ := by
  simp [decode]
  grind

theorem workspace_bounds (n a b c : Nat) (rank : Rank) :
    decode .workspace n [a,b,c] = some rank ↔
      a = 0 ∧ b = 0 ∧ c < n ∧ rank = ⟨0,0,c⟩ := by
  simp [decode]
  grind

theorem workspace_before (a b : Nat) :
    before ⟨0,0,a⟩ ⟨0,0,b⟩ ↔ a ≤ b := by
  simp [before]

theorem before_trans (a b c : Rank) (ab : before a b) (bc : before b c) : before a c := by
  simp [before] at *
  grind

theorem before_total (a b : Rank) : (before a b || before b a) = true := by
  simp [before]
  grind

variable {α : Type}

theorem ordered (items : List (Rank × α)) :
    (sorted items).Pairwise (fun a b => before a.1 b.1 = true) :=
  List.pairwise_mergeSort (le := fun a b => before a.1 b.1)
    (fun a b c => before_trans a.1 b.1 c.1) (fun a b => before_total a.1 b.1) items

theorem equal_rank_stable (items : List (Rank × α)) (rank : Rank) (x y : α)
    (prior : [(rank,x),(rank,y)].Sublist items) :
    [(rank,x),(rank,y)].Sublist (sorted items) := by
  exact List.pair_sublist_mergeSort (le := fun a b => before a.1 b.1)
    (fun a b c => before_trans a.1 b.1 c.1) (fun a b => before_total a.1 b.1)
    (by simp [before]) prior

theorem reorder_perm (items result : List α) (ranks : List Rank)
    (ok : reorder items ranks = some result) : result.Perm items := by
  unfold reorder at ok
  split at ok
  · rename_i len
    have eq := beq_iff_eq.mp len
    obtain rfl := Option.some.inj ok
    have perm := (List.mergeSort_perm (ranks.zip items) (fun a b => before a.1 b.1)).map Prod.snd
    rw [List.map_snd_zip (by omega)] at perm
    exact perm
  · contradiction

theorem ranks_count (mode : Mode) (n : Nat) (rows : List (List Nat)) (ranks : List Rank)
    (ok : rows.mapM (decode mode n) = some ranks) : ranks.length = rows.length := by
  induction rows generalizing ranks with
  | nil => simp at ok; simp [← ok]
  | cons row rows ih =>
    simp [List.mapM_cons,Option.bind_eq_some_iff] at ok
    obtain ⟨_,_,more,h,rfl⟩ := ok
    simp [ih more h]

theorem accepts_count (mode : Mode) (items result : List α) (rows : List (List Nat))
    (ok : applyRanks mode items rows = some result) : rows.length = items.length := by
  obtain ⟨ranks,accepted,h⟩ := Option.bind_eq_some_iff.mp ok
  rw [← ranks_count _ _ _ _ accepted]
  unfold reorder at h
  split at h
  · exact beq_iff_eq.mp (by assumption)
  · contradiction

theorem ranked_perm (mode : Mode) (items result : List α) (rows : List (List Nat))
    (ok : applyRanks mode items rows = some result) : result.Perm items := by
  obtain ⟨ranks,_,h⟩ := Option.bind_eq_some_iff.mp ok
  exact reorder_perm _ _ _ h

theorem report_total (files : List Contents.File) (hs : List Tar.Header) (rows : List (List Nat))
    (ok : applyRanks .report (hs.map Contents.file) rows = some files) :
    files.length = hs.length ∧ Contents.total files = Contents.total (hs.map Contents.file) := by
  have perm := ranked_perm _ _ _ _ ok
  refine ⟨perm.length_eq.trans (List.length_map ..), ?_⟩
  apply perm.foldl_eq'
  intro a _ b _ n
  exact Nat.add_right_comm _ _ _

theorem index_iff (v : Json) (i : Nat) : index? v = some i ↔ v = .num ⟨.ofNat i, 0⟩ := by
  cases v with
  | num d =>
    rcases d with ⟨m,e⟩
    cases m <;> cases e <;> simp only [index?] <;> simp
    exact ⟨congrArg Int.ofNat, Int.ofNat.inj⟩
  | _ => simp [index?]

theorem indices_exact (fields : List Json) (row : List Nat)
    (read : indices? (.arr fields) = some row) :
    fields = row.map (fun n => .num ⟨.ofNat n, 0⟩) := by
  simp only [indices?] at read
  induction fields generalizing row with
  | nil => simp at read; simp [← read]
  | cons x xs ih =>
    simp [List.mapM_cons, Option.bind_eq_some_iff] at read
    obtain ⟨n, ok, ns, more, rfl⟩ := read
    simp [ih ns more, (index_iff x n).mp ok]

theorem reply_perm (mode : Mode) (items result : List α) (reply : Json)
    (ok : applyReply mode items reply = some result) : result.Perm items := by
  cases reply with
  | arr xs =>
    obtain ⟨rows,_,ranked⟩ := Option.bind_eq_some_iff.mp ok
    exact ranked_perm _ _ _ _ ranked
  | _ => contradiction

theorem reply_count (mode : Mode) (items result : List α) (xs : List Json)
    (ok : applyReply mode items (.arr xs) = some result) : xs.length = items.length := by
  obtain ⟨rows,read,ranked⟩ := Option.bind_eq_some_iff.mp ok
  rw [← accepts_count _ _ _ _ ranked]
  clear ranked ok
  induction xs generalizing rows with
  | nil => simp at read; simp [read]
  | cons x xs ih =>
    simp [List.mapM_cons, Option.bind_eq_some_iff] at read
    obtain ⟨_,_,tail,more,rfl⟩ := read
    simp [ih tail more]

end Vnpm.Archive.PackageOrder
