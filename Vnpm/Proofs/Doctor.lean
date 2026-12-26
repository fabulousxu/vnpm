import Vnpm.Doctor.Permission

namespace Vnpm.Doctor

theorem selected (c : Check) (args : List String) (windows : Bool) :
    c ∈ actions args windows ↔ c ∈ checks ∧
      (windows = true → c.posix = false) ∧ (args = [] ∨ ∃ a ∈ args, a ∈ c.groups) := by
  cases windows <;> simp [actions]

theorem no_unrequested_repair (args : List String) (windows : Bool) (nonempty : args ≠ [])
    (noCache : "cache" ∉ args) : .verify ∉ actions args windows := by
  simp [selected, nonempty, Check.groups, noCache]

theorem ping_http_prefix (a b c : Char) (message : String)
    (digits : (a.isDigit && b.isDigit && c.isDigit) = true) :
    pingFailure (String.ofList ['E',a,b,c]) message = String.ofList [a,b,c] ++ " " ++ message := by
  simp only [pingFailure, String.toList_ofList, digits, ite_true]

theorem ping_non_http (code message : String)
    (other : ∀ a b c, code.toList = ['E',a,b,c] → (a.isDigit && b.isDigit && c.isDigit) = false) :
    pingFailure code message = message := by
  unfold pingFailure
  split
  · rename_i a b c h
    simp [other a b c h]
  · rfl

theorem bypassed_proxy (settings : Registry.Proxy.Settings) (url code message : String)
    (dest : Registry.Address.URL) (parsed : Registry.Address.parse url = some dest)
    (skip : Registry.Proxy.bypass settings dest = true) :
    proxyFailure? settings url code message = none := by
  simp [proxyFailure?, parsed, Registry.Proxy.select, skip]

theorem summary_success (cfg : Config.Layers) (reports : List Report) :
    (summary cfg reports).exitCode = 0 ↔ ∀ r ∈ reports, r.outcome.isOk = true := by
  by_cases h : reports.all (·.outcome.isOk) = true
  · simp [summary, h]
    exact List.all_eq_true.mp h
  · simp [summary, h, CLI.commandError]
    simpa [List.all_eq_true] using h

private theorem from_fold (best : String) (items : List String) :
    let picked := items.foldl (fun v x => if newer x v then x else v) best
    picked = best ∨ picked ∈ items := by
  induction items generalizing best with
  | nil => simp
  | cons x xs ih =>
    simp only [List.foldl_cons, List.mem_cons]
    rcases ih (if newer x best then x else best) with eq | mem
    · rw [eq]
      split <;> simp
    · exact .inr (.inr mem)

theorem recommended_source (current : String) (data : List Json) :
    let version := recommend current data
    version = "0.0.0" ∨ ∃ r ∈ data, version = r.text "version" ∧
      (Package.Update.truthy (r.get "lts") = true ∨
       (SemVer.Range.parse ("^" ++ current)).any (·.satisfies version) = true) := by
  unfold recommend
  dsimp only
  split
  · rcases from_fold "0.0.0" ((data.map (·.text "version")).filter fun v =>
        (SemVer.Range.parse ("^" ++ current)).any (·.satisfies v)) with zero | mem
    · exact .inl zero
    obtain ⟨mapped, valid⟩ := List.mem_filter.mp mem
    obtain ⟨r, hr, eq⟩ := List.mem_map.mp mapped
    exact .inr ⟨r, hr, eq.symm, .inr valid⟩
  · rcases from_fold "0.0.0" ((data.filter fun r => Package.Update.truthy (r.get "lts")).map
        (·.text "version")) with zero | mem
    · exact .inl zero
    obtain ⟨r, source, eq⟩ := List.mem_map.mp mem
    obtain ⟨hr, lts⟩ := List.mem_filter.mp source
    exact .inr ⟨r, hr, eq.symm, .inl lts⟩

theorem node_config_excludes (cfg : Config.Layers) (key : String) (unlisted : key ∉ nodeKeys) :
    (nodeConfig cfg).get key = none := by
  have absent (s : Config.Source) : (nodeConfig cfg).read s key = none := by
    apply List.lookup_eq_none_iff.mpr
    intro pair h
    have allowed := List.contains_iff_mem.mp (List.mem_filter.mp h).2
    apply bne_iff_ne.mpr
    exact fun eq => unlisted (eq ▸ allowed)
  simp [Config.Layers.get, Config.Layers.find, Config.priority, Config.Layers.selectFrom, absent]

theorem permission_success (req : Requirement) (problems : List Issue) :
    (permission req problems).isOk = true ↔ problems = [] := by
  cases problems <;> simp [permission] <;> first | rfl | exact Bool.false_ne_true

theorem file_accepted (req : Requirement) (name : String) (seen : Observation) :
    issues req name seen = [] ↔
      (req.missingOk = true ∧ seen.missing = true) ∨
      (seen.statError = false ∧ seen.missing = false ∧ (req.own = true → seen.owned = true) ∧
        seen.denied = false ∧ seen.readError = false) := by
  cases h : seen.missing <;> cases i : seen.statError <;> cases j : seen.denied <;>
    cases k : seen.readError <;> simp [issues, h, i, j, k] <;> split <;> simp_all

end Vnpm.Doctor
