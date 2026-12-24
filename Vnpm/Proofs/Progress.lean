import Vnpm.CLI.Progress
import Vnpm.Proofs.CI

namespace Vnpm.Config

theorem OutputStreams.default_iff (out : OutputStreams) (ci : Bool) :
    out.progressDefault ci ↔ ci = false ∧ out.stdoutTTY ∧ out.stderrTTY ∧ out.term ≠ some "dumb" := by
  simp [progressDefault,progressCapable,and_assoc]

theorem color_forced (tty : Bool) : colorFor (some (.text "always")) tty := by simp [colorFor]

theorem color_on (tty : Bool) : colorFor (some (.flag true)) tty = tty := by
  simp [colorFor,Value.truthy]

theorem color_disabled (tty : Bool) : colorFor (some (.flag false)) tty = false := by
  simp [colorFor,Value.truthy]

theorem Layers.colors (cfg : Layers) (on : cfg.get "color" = some (.flag true)) :
    cfg.stdoutColor = cfg.streams.stdoutTTY ∧ cfg.logColor = cfg.streams.stderrTTY := by
  simp [stdoutColor,logColor,on,color_on]

theorem Layers.progress_iff (cfg : Layers) :
    cfg.showProgress ↔ cfg.streams.stdoutTTY ∧ cfg.streams.stderrTTY ∧ cfg.streams.term ≠ some "dumb" ∧
      (cfg.get "progress").any Value.truthy ∧ cfg.string "loglevel" ≠ "silent" := by
  simp [showProgress,OutputStreams.progressCapable,and_assoc]

theorem Dependencies.flatten_display (cfg : Layers) :
    (flatten cfg).streams = cfg.streams ∧ (flatten cfg).logTarget = cfg.logTarget := by
  simp [flatten]

set_option maxRecDepth 4096 in
theorem defaults_progress (ctx : Context) (version : String) (streams : OutputStreams) :
    (defaults ctx version streams).bindings.lookup "progress" =
      some (.flag (streams.progressDefault (CI.detect ctx.env))) := by
  rfl

theorem defaults_ci (ctx : Context) (version : String) (streams : OutputStreams)
    (ci : CI.detect ctx.env) :
    (defaults ctx version streams).bindings.lookup "progress" = some (.flag false) := by
  simp [defaults_progress, OutputStreams.progressDefault, ci]

theorem defaults_vendor (ctx : Context) (version : String) (streams : OutputStreams)
    {name : String} (named : CI.vendor ctx.env = some name) :
    (defaults ctx version streams).bindings.lookup "progress" = some (.flag false) :=
  defaults_ci ctx version streams (CI.detected_vendor named)

end Vnpm.Config

namespace Vnpm.CLI.Progress

open Config

theorem editor_exit (cfg : Layers) (code : UInt32) :
    (editorResult cfg code).exitCode = 0 ↔ code = 0 := by
  by_cases h : code = 0 <;> simp [editorResult,h,commandError]

theorem editor_failure (cfg : Layers) (code : UInt32) (nonzero : code ≠ 0) :
    editorResult cfg code =
      {commandError cfg "" s!"editor process exited with code: {code}" with resumeProgress := true} := by
  simp [editorResult,nonzero]

theorem output_invariant (cfg : Layers) (r : Result) :
    (finish cfg r).stdout = Display.format r.stdout ∧
    (finish cfg r).exitCode = r.exitCode ∧ (finish cfg r).errorCode = r.errorCode ∧
    (finish cfg r).errorUsage = r.errorUsage ∧ (finish cfg r).resumeProgress = false := by
  exact ⟨rfl,rfl,rfl,rfl,rfl⟩

theorem display_preserves_diagnostics (cfg : Layers) (r : Result) :
    (finish cfg r).errorDetails = r.errorDetails := by
  rfl

theorem no_repaint (cfg : Layers) (r : Result)
    (off : r.resumeProgress = false ∨ cfg.showProgress = false) :
    (finish cfg r).stderr = Display.format r.stderr := by
  rcases off with h | h <;> simp [finish,h]

theorem redirected (cfg : Layers) (r : Result)
    (pipe : cfg.streams.stdoutTTY = false ∨ cfg.streams.stderrTTY = false) :
    (finish cfg r).stderr = Display.format r.stderr := by
  apply no_repaint
  right
  rcases pipe with h | h <;> simp [Layers.showProgress,OutputStreams.progressCapable,h]

theorem silent (cfg : Layers) (r : Result) (quiet : cfg.string "loglevel" = "silent") :
    (finish cfg r).stderr = Display.format r.stderr := by
  exact no_repaint cfg r (Or.inr (by simp [Layers.showProgress,quiet]))

end Vnpm.CLI.Progress
