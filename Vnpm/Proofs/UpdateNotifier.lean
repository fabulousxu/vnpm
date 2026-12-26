import Vnpm.CLI.UpdateNotifier

namespace Vnpm.CLI.UpdateNotifier

theorem eligible_iff (ctx : Context) :
    eligible ctx = true ↔ ctx.cfg.flag "update-notifier" = true ∧
      ctx.cfg.flag "offline" = false ∧ selfUpdate ctx = false ∧ Config.CI.detect ctx.env = false := by
  simp [eligible, and_assoc]

theorem self_update_iff (ctx : Context) :
    selfUpdate ctx = true ↔ ctx.cfg.isGlobal = true ∧
      (ctx.command = "install" ∨ ctx.command = "update") ∧
      ∃ arg ∈ ctx.argv, arg = "npm" ∨ arg.startsWith "npm@" = true := by
  simp [selfUpdate, and_assoc]

theorem skipped (ctx : Context) (host : Host)
    (stop : ctx.cfg.flag "update-notifier" = false ∨ ctx.cfg.flag "offline" = true ∨
      selfUpdate ctx = true ∨ Config.CI.detect ctx.env = true) :
    run ctx host = pure none := by
  have off : eligible ctx = false := by
    cases e : eligible ctx with
    | false => rfl
    | true => have := (eligible_iff ctx).mp e; grind
  simp [run, off]

theorem daily (now last : Int) : due now (some last) = true ↔ last + 86400000 < now := by
  simp [due]
  omega

theorem missing_stat (now : Int) : due now none = true := rfl

theorem retry_iff (color : Bool) (current : SemVer.Version) (spec raw : String) :
    decideVersion color current spec raw = .retry ↔ spec = "*" ∧
      ∃ latest, SemVer.parse raw = some latest ∧ SemVer.cmp current latest = .gt := by
  unfold decideVersion
  split <;> simp_all
  split <;> simp_all

theorem advertised (ctx : Context) (current : SemVer.Version) (spec : String) (now : Int)
    (doc : Json) (message : String) (shown : select ctx current spec now doc = .done (some message)) :
    ∃ candidate latest,
      Registry.Pick.pick doc spec (Registry.ReleasePolicy.options ctx.cfg "npm" now ctx.node) =
        .ok candidate ∧
      SemVer.parse (candidate.text "version") = some latest ∧
      SemVer.cmp current latest = .lt ∧
      message = banner ctx.cfg.logColor current latest (candidate.text "version") := by
  unfold select at shown
  dsimp only at shown
  split at shown
  · simp at shown
  · rename_i candidate picked
    unfold decideVersion at shown
    split at shown
    · simp at shown
    · rename_i latest parsed
      split at shown
      · rename_i newer
        exact ⟨candidate,latest,picked,parsed,newer, by simpa using shown.symm⟩
      · split at shown <;> simp at shown
      · simp at shown

end Vnpm.CLI.UpdateNotifier
