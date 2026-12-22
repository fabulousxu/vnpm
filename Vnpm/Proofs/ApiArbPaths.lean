import Vnpm.Api.ArbPaths
import Vnpm.Proofs.Retirement

namespace Vnpm.Api.ArbPaths
open Lockfile.Legacy

theorem relative_self (base : String) : relative base base = "" := by
  have h (xs : List String) : Config.Path.relativeParts xs xs = [] := by
    induction xs with
    | nil => rfl
    | cons x tail ih => simp [Config.Path.relativeParts,ih]
  unfold relative Config.Path.relative
  rw [h]
  apply String.ext
  simp [portable]

theorem separators (s : String) : '\\' ∉ (portable s).toList := by
  rw [portable, String.toList_map]
  intro bad
  obtain ⟨c,_,h⟩ := List.mem_map.mp bad
  split at h <;> simp_all

theorem common_dir (part : String) (fromDir toDir : List String) :
    Config.Path.relativeParts (part :: fromDir) (part :: toDir) =
      Config.Path.relativeParts fromDir toDir := by
  simp [Config.Path.relativeParts]

theorem retirement (parent base digest : String) :
    ∃ suffix : List Char, suffix.length ≤ 8 ∧ (∀ c ∈ suffix, c.isAlphanum = true) ∧
      retire parent base digest = Config.Path.absolute parent
        ("." ++ (Config.Path.sections base).getLast?.getD "" ++ "-" ++ String.ofList suffix) := by
  exact ⟨Runtime.Retirement.tag digest, Runtime.Retirement.tag_length digest,
    Runtime.Retirement.tag_chars digest,rfl⟩

theorem extension (name : Json) (base : String) (path : Option String) (bad : base.endsWith ".tgz" = false) :
    version name base path = .ok .null := by simp [version,bad]

theorem registry_priority (name : Json) (base before : String) (path : Option String)
    (tgz : base.endsWith ".tgz" = true) (found : registryName base path = some before) :
    version name base path = .ok (fromName base before) := by
  simp [version,tgz,found]

theorem local_name (base name : String) (tgz : base.endsWith ".tgz" = true) :
    version (.str name) base none = .ok (fromName base name) := by
  simp [version,tgz,registryName,fallback]

theorem registry_segment (base before : String) (path : Option String)
    (ok : registryName base path = some before) :
    ∃ url, path = some url ∧
      let parts := (url.drop 1).toString.splitOn "/-/"
      parts.getLast? = some base ∧ parts.dropLast.getLast? = some before := by
  cases path with
  | none => contradiction
  | some url =>
    simp [registryName,guard] at ok
    split at ok <;> simp_all <;> try contradiction

theorem parsed (base source name version : String)
    (ok : fromBase base source = some (name,version)) :
    base.endsWith ".tgz" = true ∧ ∃ text v, SemVer.parse text false = some v ∧ v.format = version := by
  simp only [fromBase,bind,Option.bind_eq_some_iff,SemVer.valid,Option.map_eq_some_iff] at ok
  obtain ⟨project,_,_,guarded,v,⟨ver,hv,fmt⟩,pair⟩ := ok
  simp [guard] at guarded
  simp [pure] at pair
  exact ⟨guarded.2,_,ver,hv,fmt.trans pair.2⟩

end Vnpm.Api.ArbPaths
