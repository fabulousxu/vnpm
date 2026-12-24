import Vnpm.Proofs.Export
import Vnpm.Proofs.Progress
import Vnpm.Lifecycle.Environment
import Vnpm.Diff.Plan
import Vnpm.CLI.Run

namespace Vnpm.Config

theorem Environment.only_set (env : Environment) (name value : String) :
    (env.set name value).filter (·.1 == name) = [(name,value)] := by
  simp [Environment.set,List.filter_filter]

theorem Layers.stdout_independent (cfg : Layers) (stderr : Bool) (term : Option String) :
    ({cfg with streams := {cfg.streams with stderrTTY := stderr, term}} : Layers).stdoutColor =
      cfg.stdoutColor := rfl

theorem Layers.log_independent (cfg : Layers) (stdout : Bool) (term : Option String) :
    ({cfg with streams := {cfg.streams with stdoutTTY := stdout, term}} : Layers).logColor =
      cfg.logColor := rfl

end Vnpm.Config

namespace Vnpm.Lifecycle

open Config

theorem command_color (ctx : Context) (snapshot cfg : Layers) (paths : Paths)
    (npmBin command : String) (platform : Platform) (ci : String) :
    ((commandEnv ctx snapshot cfg paths npmBin command platform ci).filter (·.1 == "COLOR")) =
      [("COLOR", if cfg.stdoutColor then "1" else "0")] := by
  apply Environment.only_lookup
  · exact Environment.ordered_nodup _ _
  simp [commandEnv, commandAssignments, Environment.ordered_lookup, List.lookup]

theorem command_color_auto (ctx : Context) (snapshot cfg : Layers) (paths : Paths)
    (npmBin command : String) (platform : Platform) (ci : String)
    (auto : cfg.get "color" = some (.flag true)) :
    (commandEnv ctx snapshot cfg paths npmBin command platform ci).lookup "COLOR" =
      some (if cfg.streams.stdoutTTY then "1" else "0") := by
  simp [commandEnv, commandAssignments, Environment.ordered_lookup, List.lookup, (cfg.colors auto).1]

end Vnpm.Lifecycle

namespace Vnpm.Diff

theorem patch_color (cfg : Config.Layers) (auto : cfg.get "color" = some (.flag true)) :
    (options cfg).color = cfg.streams.stdoutTTY :=
  (cfg.colors auto).1

theorem options_stderr (cfg : Config.Layers) (err : Bool) :
    options {cfg with streams := {cfg.streams with stderrTTY := err}} = options cfg := rfl

end Vnpm.Diff

namespace Vnpm.CLI.Run

theorem node_gyp_array (cfg : Config.Layers) (v : Config.Value)
    (found : cfg.get "node-gyp" = some v) (array : v.slots?.isSome) :
    nodeGyp cfg = v.render := by
  cases v <;> simp [Config.Value.slots?,nodeGyp,Config.Value.truthy,found] at *

theorem listing_stderr (cfg : Config.Layers) (err : Bool) (pkg : Json) (ws : Option String)
    (last : Bool) :
    listing {cfg with streams := {cfg.streams with stderrTTY := err}} pkg ws last =
      listing cfg pkg ws last := rfl

theorem parseable_streams (cfg : Config.Layers) (streams : Config.OutputStreams) (pkg : Json)
    (ws : Option String) (last : Bool) (machine : cfg.flag "parseable") :
    listing {cfg with streams} pkg ws last = listing cfg pkg ws last := by
  have enabled : ({cfg with streams} : Config.Layers).flag "parseable" = true := machine
  have level : ({cfg with streams} : Config.Layers).string "loglevel" = cfg.string "loglevel" := rfl
  simp [listing, machine, enabled, level]

end Vnpm.CLI.Run
