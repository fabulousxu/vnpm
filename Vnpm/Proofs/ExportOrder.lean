import Vnpm.Proofs.ProductionEnv

namespace Vnpm.Config.Export

/-- The installed version is an additional default-layer property with
    no entry in the definition defaults. A string is never undefined. -/
theorem version_is_dynamic (cfg : Layers) (s : String) :
    isDefault cfg "npm-version" [.text s] = false := by
  have missing : defaultEntries.lookup "npm-version" = none := by decide
  simp [isDefault, missing]

theorem field_order (ctx : Context) (cfg : Layers) (paths : Paths) (bin : String) :
    (fields ctx cfg paths bin).map Prod.fst =
      (ctx.env.map Prod.fst ++ (assignments ctx cfg paths bin).map Prod.fst).eraseDups := by
  rw [fields, Environment.ordered_keys]
  simp [strings, Function.comp_def]

theorem process_order (ctx : Context) (cfg : Layers) (paths : Paths) (bin : String) :
    (apply ctx cfg paths bin).map Prod.fst = (fields ctx cfg paths bin).map Prod.fst := by
  simp [apply, Function.comp_def]

theorem unique (ctx : Context) (cfg : Layers) (paths : Paths) (bin : String) :
    ((apply ctx cfg paths bin).map Prod.fst).Nodup := by
  rw [process_order]
  exact Environment.ordered_nodup _ _

theorem process_value (ctx : Context) (cfg : Layers) (paths : Paths) (bin name : String) :
    (apply ctx cfg paths bin).lookup name =
      (((assignments ctx cfg paths bin).reverse.lookup name).map Value.render).or
        (ctx.env.lookup name) := by
  have text : (strings ctx.env).lookup name = (ctx.env.lookup name).map Value.text :=
    Edit.map_values_lookup _ _ _
  rw [render_lookup, fields, Environment.ordered_lookup, text]
  cases (assignments ctx cfg paths bin).reverse.lookup name <;>
    cases ctx.env.lookup name <;> rfl

theorem launch_paths (ctx : Context) (cfg : Layers) (paths : Paths) (bin : String) :
    let result := apply ctx cfg paths bin
    result.lookup "npm_execpath" = some bin ∧ result.lookup "npm_node_execpath" = some ctx.nodeExe ∧
    result.lookup "NODE" = some ctx.nodeExe := by
  simp [process_value, assignments, strings, List.lookup,Value.render]

end Vnpm.Config.Export

namespace Vnpm.Lifecycle

open Config

theorem command_order (ctx : Context) (snapshot cfg : Layers) (paths : Paths)
    (bin command : String) (platform : Platform) (ci : String) :
    (commandEnv ctx snapshot cfg paths bin command platform ci).map Prod.fst =
      ((Export.apply ctx snapshot paths bin).map Prod.fst ++
       (commandAssignments cfg command platform ci).map Prod.fst).eraseDups := by
  rw [commandEnv, Environment.ordered_keys, List.map_append]

theorem command_unique (ctx : Context) (snapshot cfg : Layers) (paths : Paths)
    (bin command : String) (platform : Platform) (ci : String) :
    ((commandEnv ctx snapshot cfg paths bin command platform ci).map Prod.fst).Nodup :=
  Environment.ordered_nodup _ _

theorem command_values (ctx : Context) (snapshot cfg : Layers) (paths : Paths)
    (bin command : String) (platform : Platform) (ci : String) :
    let result := commandEnv ctx snapshot cfg paths bin command platform ci
    result.lookup "npm_command" = some command ∧
      result.lookup "npm_config_user_agent" = some (userAgent cfg platform ci) ∧
      result.lookup "npm_execpath" = some bin := by
  have entry := (Export.launch_paths ctx snapshot paths bin).1
  simp only [commandEnv, Environment.ordered_lookup, commandAssignments]
  split <;> simp [List.lookup,entry]

end Vnpm.Lifecycle
