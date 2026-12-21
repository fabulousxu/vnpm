import Vnpm.CLI.Launcher

namespace Vnpm.CLI.Launcher

open Config

theorem different_project {pkg : Json} (other : pkg.text "name" ≠ "npm") :
    version pkg = npmVersion := by
  simp [version,other]

theorem version_source {pkg : Json} (changed : version pkg ≠ npmVersion) :
    pkg.text "name" = "npm" ∧ version pkg = pkg.text "version" ∧
    ∃ v, SemVer.parse (pkg.text "version") = some v ∧ v.full = pkg.text "version" := by
  by_cases app : pkg.text "name" = "npm"
  · refine ⟨app, ?_⟩
    cases h : SemVer.parse (pkg.text "version") with
    | none => simp [version,app,h] at changed
    | some v =>
      by_cases exactVersion : v.full = pkg.text "version"
      · exact ⟨by simp [version,app,h,exactVersion], v, rfl, exactVersion⟩
      · simp [version,app,h,exactVersion] at changed
  · exact False.elim (changed (different_project app))

theorem config_version (cfg : Layers) (s : Source) (value : Layer) (h : s ≠ .defaults) :
    (cfg.set s value).toolVersion = cfg.toolVersion := by
  simp [Layers.toolVersion,Layers.read,Layers.set,Ne.symm h]

theorem project_ineligible {cfg : Layers} {key : String} {v : Value}
    (key_ok : key ∈ ["prefix", "userconfig", "globalconfig"])
    (set : cfg.read .project key = some v) : trusted cfg = false := by
  cases h : trusted cfg with
  | false => rfl
  | true =>
    have absent := List.all_eq_true.mp h key key_ok
    simp [set] at absent

theorem project_own {cfg : Layers} {key : String} {v : Value}
    (key_ok : key ∈ ["prefix", "userconfig", "globalconfig"])
    (set : cfg.read .project key = some v) (paths : Paths) (own : String)
    (installed : List String) :
    select cfg paths own installed = own := by
  simp [select,roots,project_ineligible key_ok set]

theorem relative_own (cfg : Layers) {paths : Paths}
    (rel : paths.globalPrefix.startsWith "/" = false) (own : String)
    (installed : List String) :
    select cfg paths own installed = own := by
  simp [select,roots,rel]

theorem selected {cfg : Layers} {paths : Paths} {own : String} {installed : List String}
    (different : select cfg paths own installed ≠ own) :
    trusted cfg = true ∧ paths.globalPrefix.startsWith "/" = true ∧
      select cfg paths own installed ∈ roots cfg paths ∧
      select cfg paths own installed ∈ installed := by
  unfold select at different ⊢
  cases found : (roots cfg paths).find? (installed.contains ·) with
  | none =>
    rw [found] at different
    exact False.elim (different rfl)
  | some d =>
    have mem := List.mem_of_find?_eq_some found
    have known := List.find?_some found
    have allowed : trusted cfg = true ∧ paths.globalPrefix.startsWith "/" = true := by
      unfold roots at mem
      split at mem
      · simp at mem
      · rename_i h
        simpa using h
    exact ⟨allowed.1, allowed.2, mem, List.contains_iff_mem.mp known⟩

theorem first_valid {cfg : Layers} {paths : Paths} {own d : String} {tail installed : List String}
    (dirs : roots cfg paths = d :: tail) (ok : d ∈ installed) :
    select cfg paths own installed = d := by
  simp [select,dirs,ok]

theorem script_components {entry handler : Bool} (ok : verifiedScript entry handler = true) :
    entry = true ∧ handler = true := by
  simpa [verifiedScript] using ok

theorem script_verified (own : String) (verified : List String) :
    script own verified = executable own .npm ∨
    ∃ root ∈ scriptRoots own, root ∈ verified ∧ script own verified = scriptPath root := by
  unfold script
  cases found : (scriptRoots own).find? (verified.contains ·) with
  | none => exact .inl rfl
  | some d =>
    exact .inr ⟨d,List.mem_of_find?_eq_some found,List.contains_iff_mem.mp (List.find?_some found),rfl⟩

theorem script_staged {root : String} {verified : List String} (known : root ∈ verified) :
    script root verified = scriptPath root := by
  simp [script,scriptRoots,known]

end Vnpm.CLI.Launcher
