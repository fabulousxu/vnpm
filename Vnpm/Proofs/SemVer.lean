import Vnpm.SemVer.Order

namespace Vnpm.SemVer

open Std
attribute [local instance] lexOrd

theorem decimal_bounded {loose : Bool} {text : String} {n : Nat} (h : decimal? loose text = some n) :
    n ≤ maxSafe ∧ text.toNat? = some n := by
  simp [decimal?, Option.bind_eq_some_iff, guard] at h
  grind

theorem compareIds_swap (as bs : List String) : compareIds as bs = (compareIds bs as).swap := by
  induction as generalizing bs with
  | nil => cases bs <;> rfl
  | cons a as ih =>
    cases bs with
    | nil => rfl
    | cons b bs =>
      by_cases h : a = b
      · subst b; simp [compareIds, ih bs]
      · simp [compareIds, h, Ne.symm h]
        exact OrientedOrd.eq_swap

theorem cmp_swap (a b : Version) : cmp a b = (cmp b a).swap := by
  unfold cmp
  rw [Bool.and_comm b.regular a.regular]
  split
  · exact OrientedOrd.eq_swap
  · have hs : compare b.mainRank a.mainRank = (compare a.mainRank b.mainRank).swap :=
      OrientedOrd.eq_swap
    rw [hs]
    cases compare a.mainRank b.mainRank with
    | lt | gt => rfl
    | eq => exact compareIds_swap _ _

theorem cmp_self (a : Version) : cmp a a = .eq := by
  have h := cmp_swap a a
  cases eq : cmp a a <;> simp_all

theorem cmp_irrelevant_build (a b : Version) (left right : List String) :
    cmp { a with build := left } { b with build := right } = cmp a b := rfl

theorem cmp_regular {a b : Version} (ha : a.regular) (hb : b.regular) :
    cmp a b = compare a.rank b.rank := by
  simp [cmp, ha, hb]

theorem cmp_regular_eq {a b : Version} (ha : a.regular) (hb : b.regular) :
    cmp a b = .eq ↔ a.rank = b.rank := by
  rw [cmp_regular ha hb]
  exact LawfulEqOrd.compare_eq_iff_eq

theorem cmp_regular_trans {a b c : Version} (ha : a.regular) (hb : b.regular) (hc : c.regular)
    (ab : (cmp a b).isLE) (bc : (cmp b c).isLE) : (cmp a c).isLE := by
  rw [cmp_regular ha hb] at ab
  rw [cmp_regular hb hc] at bc
  rw [cmp_regular ha hc]
  exact TransOrd.isLE_trans ab bc

theorem cmp_regular_lt_trans {a b c : Version} (ha : a.regular) (hb : b.regular) (hc : c.regular)
    (ab : cmp a b = .lt) (bc : cmp b c = .lt) : cmp a c = .lt := by
  rw [cmp_regular ha hb] at ab
  rw [cmp_regular hb hc] at bc
  rw [cmp_regular ha hc]
  exact TransCmp.lt_trans ab bc

end Vnpm.SemVer
