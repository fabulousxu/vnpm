import Vnpm.Api.ArbQueryUpdates
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbQueryUpdates
open ArbDecision Graph.Query.Updates

theorem dependency_only (read : String → Bool) :
    follow read (rules.get "candidate") =
      .bool (read "dependency" && read "public") := by
  change follow read (candidate.encode id Json.bool) = _
  simp [candidate,ArbNodeFlags.wire_any]

theorem cutoff_iff (read : String → Bool) :
    follow read (rules.get "limited") =
      .bool (read "time" && read "before" && read "ordinary") := by
  change follow read (limited.encode id Json.bool) = _
  simp [limited,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem date_iff (read : String → Bool) :
    follow read (rules.get "released") =
      .bool (read "published" && read "within") := by
  change follow read (released.encode id Json.bool) = _
  simp [released,ArbNodeFlags.wire_any]

theorem preserved (rs : List Release) :
    ((sorted rs).map Release.raw).Perm (rs.map Release.raw) :=
  List.Perm.map _ (List.mergeSort_perm _ _)

theorem parse_raw (a : String) (r : Release) (h : parse a = .ok r) : r.raw = a := by
  unfold parse at h
  cases ha : ArbNodeRelations.version "string" a with
  | error => simp [ha,bind,Except.bind] at h
  | ok v =>
    simp [ha,bind,Except.bind,pure,Except.pure] at h
    exact congrArg Release.raw h.symm

theorem raw_keys (ks : List String) (rs : List Release) (h : ks.mapM parse = .ok rs) :
    rs.map Release.raw = ks := by
  induction ks generalizing rs with
  | nil => simp [List.mapM_nil,pure,Except.pure] at h; simp [← h]
  | cons k ks ih =>
    cases hp : parse k with
    | error => simp [List.mapM_cons,hp,bind,Except.bind] at h
    | ok r =>
      cases ht : ks.mapM parse with
      | error => simp [List.mapM_cons,hp,ht,bind,Except.bind] at h
      | ok tail =>
        simp [List.mapM_cons,hp,ht,bind,Except.bind,pure,Except.pure] at h
        simp [← h,parse_raw k r hp,ih tail ht]

theorem keys_preserved (ks out : List String) (h : versions ks = .ok out) : out.Perm ks := by
  match ks with
  | [] | [_] => cases h; exact List.Perm.refl _
  | a :: b :: ks =>
    cases hb : parse b with
    | error => simp [versions,hb,bind,Except.bind] at h
    | ok rb =>
      cases ha : parse a with
      | error => simp [versions,hb,ha,bind,Except.bind] at h
      | ok ra =>
        cases ht : ks.mapM parse with
        | error => simp [versions,hb,ha,ht,bind,Except.bind] at h
        | ok tail =>
          simp [versions,hb,ha,ht,bind,Except.bind,pure,Except.pure] at h
          rw [← h]
          simpa [parse_raw a ra ha,parse_raw b rb hb,raw_keys ks tail ht] using
            preserved (ra :: rb :: tail)

theorem singleton (raw : String) : versions [raw] = .ok [raw] := by rfl

theorem second_error (a b : String) (rest : List String) (e : Error) (h : parse b = .error e) :
    versions (a :: b :: rest) = .error e := by simp [versions,h,bind,Except.bind]

theorem greater_iff (raw kind value : String) (r : Release) (current : SemVer.Version)
    (ha : parse raw = .ok r) (hc : ArbNodeRelations.version kind value = .ok current) :
    greater raw kind value = .ok (.bool true) ↔ SemVer.cmp r.version current = .gt := by
  cases h : SemVer.cmp r.version current <;> simp [greater,ha,hc,newer,h,bind,Except.bind,pure,Except.pure]

theorem prerelease (raw kind value : String) (r : Release) (current : SemVer.Version)
    (ha : parse raw = .ok r) (hc : ArbNodeRelations.version kind value = .ok current)
    (pre : r.version.pre.isEmpty = false) :
    transition raw kind value = .ok (.str "") := by
  simp [transition,hc,ha,change,pre,Id.run,bind,Except.bind,pure,Except.pure]

theorem range_iff (raw spec : String) (inside : Bool) (r : Release) (h : parse raw = .ok r) :
    edge raw spec inside = .ok (.bool true) ↔
    (SemVer.Range.parse spec).any (·.test r.version) = inside := by
  cases he : (SemVer.Range.parse spec).any (·.test r.version) <;>
    cases inside <;> simp [edge,h,matching,he,bind,Except.bind,pure,Except.pure]

theorem complement (raw spec : String) (r : Release) (h : parse raw = .ok r) :
    edge raw spec true = .ok (.bool true) ↔ edge raw spec false ≠ .ok (.bool true) := by
  rw [range_iff _ _ _ r h,Ne,range_iff _ _ _ r h]
  simp

end Vnpm.Api.ArbQueryUpdates
