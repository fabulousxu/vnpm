import Vnpm.Runtime.ApiPack
import Vnpm.Proofs.PackPlan
import Vnpm.Proofs.Writer

namespace Vnpm.Api.Pack

open Vnpm.Archive Package Registry.SourcePolicy

theorem named_directory (s : Spec.Result) (p : Json) (h : kind s = "directory") :
    authorize s p true false = .ok () := by simp [authorize,permission,h]

theorem registry_download (s : Spec.Result) (p : Json) (h : kind s = "remote") :
    authorize s p false true = .ok () := by simp [authorize,permission,h]

theorem no_local_redirect (s : Spec.Result) (p : Json)
    (h : kind s ≠ "remote") (deny : lookup p (kind s) ≠ "all") :
    authorize s p false true ≠ .ok () := by simp [authorize,permission,allowed,h,deny]

theorem obey_policy (s : Spec.Result) (p : Json) (root : Bool)
    (h : kind s ≠ "directory") (deny : lookup p (kind s) = "none") :
    authorize s p root false ≠ .ok () := by simp [authorize,permission,allowed,h,deny]

theorem hook_scope (s : Spec.Result) (ignore write : Bool) :
    (describe s ignore write).get "hooks" = .bool true ↔
      s.type = "directory" ∧ ignore = false := by
  change Json.bool (s.type == "directory" && !ignore) = .bool true ↔ _
  simp

theorem write_selected (s : Spec.Result) (ignore write : Bool) :
    (describe s ignore write).get "write" = .bool write := by rfl

theorem check_clean (t : Graph.Tree) :
    checkOverrides t = .ok () ↔ ¬ ∃ n ∈ t.all, n.isRoot = false ∧ n.overridden = true ∧
        Graph.Bundle.bundler t n.location = some "" := by
  have empty : PackPlan.offenders t = [] ↔ ¬ ∃ n ∈ t.all, n.isRoot = false ∧ n.overridden = true ∧
        Graph.Bundle.bundler t n.location = some "" := by
    constructor
    · rintro eq ⟨n,mem,a,b,c⟩
      have m := (PackPlan.offender_iff t n.name).mpr ⟨n,mem,a,b,c,rfl⟩
      simp [eq] at m
    · intro clean
      cases eq : PackPlan.offenders t with
      | nil => rfl
      | cons name rest =>
        obtain ⟨n,mem,a,b,c,_⟩ := (PackPlan.offender_iff t name).mp (by simp [eq])
        exact False.elim (clean ⟨n,mem,a,b,c⟩)
  rw [← empty]
  simp [checkOverrides]

theorem refusal_details (t : Graph.Tree) (e : Error) (failed : checkOverrides t = .error e) :
    e.code = "EBUNDLEOVERRIDE" ∧
    e.details = [("packages",.arr ((PackPlan.offenders t).map Json.str))] ∧
    PackPlan.offenders t ≠ [] := by
  simp only [checkOverrides] at failed
  split at failed
  · contradiction
  · rename_i nonempty
    cases failed
    simpa using nonempty

theorem safe_output {pkg : Json} {name : Path} (ok : destination pkg = .ok name) :
    name.parts.length = 1 ∧ name.parts.all safePart = true := by
  unfold destination at ok
  cases h : Contents.destination (component pkg "name") (component pkg "version")
    <;> simp [h,Except.mapError] at ok
  subst name
  obtain ⟨hp,valid⟩ := Contents.destination_single h
  simp [hp,valid]

theorem transmitted (files : Array Entry) (messages : List (String × String)) (bound : Nat)
    (p : Wire.Packet) (ok : archive files messages bound = .ok p) :
    p.metadata = warnings messages ∧ p.body.size ≤ bound ∧
    ∃ actual, Tar.read p.body = .ok actual ∧ Writer.contents actual = Writer.contents files := by
  unfold archive at ok
  split at ok
  · contradiction
  · rename_i bytes written
    cases ok
    exact ⟨rfl,Writer.round_trip files bound bytes written⟩

theorem archive_failed (files : Array Entry) (messages : List (String × String)) (bound : Nat)
    (e : String) (failed : Writer.write files bound = .error e) :
    archive files messages bound = .error {code := "TAR_BAD_ARCHIVE",message := e} := by
  simp [archive,failed]

end Vnpm.Api.Pack
