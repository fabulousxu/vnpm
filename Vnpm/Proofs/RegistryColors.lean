import Vnpm.Proofs.CommandColors
import Vnpm.Commands.Outdated
import Vnpm.Commands.Search
import Vnpm.Commands.View
import Vnpm.Runtime.Exec
import Vnpm.Install.Diagnostics
import Vnpm.Install.Output

namespace Vnpm

open Config

namespace ViewCommand

theorem render_json (cfg : Layers) (fields : List String) (data : Registry.View.Data)
    (now : Int) (rows : Registry.View.Rows) (json : cfg.flag "json")
    (project : Registry.View.project data fields true = .ok rows) :
    render cfg fields data now = .ok {json := Registry.View.jsonResult rows} := by
  simp [render,json,project,Except.mapError]
  rfl

theorem render_json_error (cfg : Layers) (fields : List String) (data : Registry.View.Data)
    (now : Int) (e : Package.Query.Error) (json : cfg.flag "json")
    (project : Registry.View.project data fields true = .error e) :
    render cfg fields data now = .error (CLI.commandError cfg e.code e.message) := by
  simp [render,json,project,Except.mapError]
  rfl

end ViewCommand

namespace OutdatedCommand

theorem render_stderr (cfg : Layers) (rows : List Graph.Outdated.Row) (errors : String)
    (err : Bool) :
    render {cfg with streams := {cfg.streams with stderrTTY := err}} rows errors =
      render cfg rows errors := rfl

theorem render_status (cfg : Layers) (rows : List Graph.Outdated.Row) (errors : String) :
    (render cfg rows errors).exitCode = 0 ↔ rows = [] := by
  cases rows <;> simp [render]

theorem render_machine (cfg : Layers) (streams : OutputStreams)
    (rows : List Graph.Outdated.Row) (errors : String)
    (machine : cfg.flag "json" ∨ cfg.flag "parseable") :
    render {cfg with streams} rows errors = render cfg rows errors := by
  have flags (k : String) : ({cfg with streams} : Layers).flag k = cfg.flag k := rfl
  rcases machine with h | h <;> simp [render,flags,h]

end OutdatedCommand

namespace SearchCommand

theorem output_stderr (cfg : Layers) (err : Bool) (args : List String) (packages : List Json) :
    output {cfg with streams := {cfg.streams with stderrTTY := err}} args packages =
      output cfg args packages := rfl

theorem row_parseable (pkg : Json) (terms other : List String) (a b : Bool) :
    row pkg terms true a = row pkg other true b := by
  simp [row]

theorem output_json (cfg : Layers) (streams : OutputStreams) (args : List String)
    (packages : List Json) (json : cfg.flag "json") :
    output {cfg with streams} args packages = output cfg args packages := by
  have enabled : ({cfg with streams} : Layers).flag "json" = true := json
  simp [output,enabled,json]

end SearchCommand

theorem Install.Output.display_stderr (cfg : Layers) (err : Bool) (plan : Install.Diff.Plan)
    (summary : Install.Output.Summary) (ms : Nat) (dry : Bool) :
    display {cfg with streams := {cfg.streams with stderrTTY := err}} plan summary ms dry =
      display cfg plan summary ms dry := rfl

theorem Install.Output.display_json (cfg : Layers) (plan : Install.Diff.Plan)
    (summary : Install.Output.Summary) (ms : Nat) (dry : Bool) (json : cfg.flag "json")
    (visible : cfg.string "loglevel" ≠ "silent") :
    display cfg plan summary ms dry = summary.json.render "  " ++ "\n" := by
  simp [display,visible,json]

theorem Install.Command.warning_stdout (cfg : Layers) (out : Bool) (key msg : String) :
    warning {cfg with streams := {cfg.streams with stdoutTTY := out}} key msg =
      warning cfg key msg := rfl

theorem Install.Diagnostics.engines_stdout (cfg : Layers) (out : Bool) (s : Resolver.Settings)
    (nodes : List Graph.Node) :
    engineWarnings {cfg with streams := {cfg.streams with stdoutTTY := out}} s nodes =
      engineWarnings cfg s nodes := rfl

theorem Runtime.HttpClient.retry_stdout (cfg : Layers) (out : Bool) (origin : String)
    (sri : Option String) :
    retryWarning {cfg with streams := {cfg.streams with stdoutTTY := out}} origin sri =
      retryWarning cfg origin sri := rfl

theorem Runtime.ExecCommand.banner_stderr (cfg : Layers) (err : Bool)
    (target : Runtime.ExecCommand.RunAt) :
    banner {cfg with streams := {cfg.streams with stderrTTY := err}} target =
      banner cfg target := rfl

end Vnpm
