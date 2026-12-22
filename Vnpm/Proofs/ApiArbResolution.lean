import Vnpm.Api.ArbResolution
import Vnpm.Graph.Virtual

namespace Vnpm.Api.ArbResolution
open Package Lockfile.Legacy

theorem source_iff (override virtual : Bool) (kind : String) :
    base override virtual kind = .sourceRoot ↔ override = true ∧ virtual = true := by
  unfold base
  split <;> simp_all <;> grind

theorem archive_iff (override virtual : Bool) (kind : String) :
    base override virtual kind = .archive ↔ override = false ∧ kind = "file" := by
  unfold base
  split <;> simp_all <;> grind

theorem archive_parent (virtual : Bool) (fetch : String) :
    choose false virtual "file" fetch = .str (Config.Path.parent fetch) := by
  simp [choose,base]

theorem file_iff (kind : String) (hosted wild : Bool) :
    format kind hosted wild = .localPath ↔ kind = "file" ∨ kind = "directory" := by
  unfold format
  split <;> simp_all <;> grind

theorem authenticated (kind : String) (normal : kind ≠ "file" ∧ kind ≠ "directory")
    (secure wild : Bool) (fetch : String) (dest : Option String) :
    present kind true true secure wild fetch dest = .arr [.str "hosted",.str "https"] := by
  simp [present,format,normal.1,normal.2,useHttps]

theorem local_relative (r : Spec.Request) (p : Spec.Local) (dest : String) :
    normalized ⟨r,.path p⟩ (some dest) = "file:" ++ relative dest p.fetch := by
  cases h : p.archive <;> simp [normalized,format,Spec.Result.type,h,fileValue,Spec.Result.fetch?]

theorem git_destination (r : Spec.Request) (g : Spec.Git) (dest : Option String) :
    normalized ⟨r,.git g⟩ dest = gitUrl g := by
  cases h : g.hosted <;> simp [normalized,format,Spec.Result.type,h]

theorem absolute_compatibility (s : Spec.Result) :
    normalized s =
      match s.source with
      | .path path => "file:" ++ path.fetch
      | .git repo => gitUrl repo
      | _ => if s.request.rawSpec == "*" then s.request.raw else s.request.rawSpec := by
  cases s with
  | mk r src =>
    cases src with
    | path p =>
      cases h : p.archive <;> simp [normalized,format,Spec.Result.type,h,fileValue,Spec.Result.fetch?]
    | git g => exact git_destination r g none
    | registry c =>
      cases c <;> cases h : (r.rawSpec == "*") <;>
        simp [normalized,format,h,Spec.Result.type,Spec.Constraint.type]
    | alias req c =>
      cases h : (r.rawSpec == "*") <;> simp [normalized,format,h,Spec.Result.type]
    | remote url =>
      cases h : (r.rawSpec == "*") <;> simp [normalized,format,h,Spec.Result.type]

theorem invalid_preserved (ctx : Spec.Context) (raw : String) (error : Spec.Error)
    (failed : Spec.parse ctx raw = .error error) : Graph.Virtual.consistent ctx raw = raw := by
  by_cases empty : raw.isEmpty = true
  · have h := String.isEmpty_iff.mp empty
    simp [Graph.Virtual.consistent,h]
  · simp [Graph.Virtual.consistent,empty,failed]

end Vnpm.Api.ArbResolution
