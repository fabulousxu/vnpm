import Vnpm.Config.Export
import Vnpm.Proofs.Edit
import Vnpm.Proofs.OrderedEnv

namespace Vnpm.Config

theorem Environment.lookup_set (env : Environment) (key value : String) :
    (env.set key value).lookup key = some value := by
  simp [Environment.set]

namespace Export

theorem excluded {key : String} (cfg : Layers)
    (h : key.startsWith "/" ∨ key.startsWith "@" ∨ key.startsWith "_" ∨
      (deprecated.lookup key).isSome ∨ key ∈ noEnvExport) :
    entry? cfg key = none := by
  have blocked : eligible key = false := by
    rcases h with h | h | h | h | h <;> simp [eligible, publicKey, h]
  simp [entry?, blocked, guard]

theorem generated_key {cfg : Layers} {entry : String × String} (h : entry ∈ variables cfg) :
    ∃ key, eligible key ∧ entry.1 = envName key ∧ entry.2 = encodeList (cfg.values key) := by
  obtain ⟨key, _, found⟩ := List.mem_filterMap.mp h
  refine ⟨key, ?_⟩
  simp [entry?, guard, Option.bind_eq_some_iff] at found
  grind

theorem env_source_unchanged (cfg : Layers) (key : String) (v : Value)
    (source : cfg.find key = some (.env, v)) : entry? cfg key = none := by
  simp [entry?, source, guard, show (Source.env == Source.cli) = false from rfl,
    show (Source.env != Source.env) = false from rfl]

theorem array_shape (cfg : Layers) (key : String) (src : Source) (v : Value)
    (found : cfg.find key = some (src,v)) (array : v.slots?.isSome) :
    arrayValue cfg key = true := by
  simp [arrayValue,found,array]

theorem array_distinct (cfg : Layers) (key : String) (src : Source) (v : Value)
    (found : cfg.find key = some (src,v)) (array : v.slots?.isSome)
    (scalar : defaultEntries.lookup key ≠ some .emptyList) :
    isDefault cfg key (cfg.values key) = false := by
  simp [isDefault,array_shape _ _ _ _ found array,scalar]

theorem array_exported (cfg : Layers) (key : String) (src : Source) (v : Value)
    (accepted : eligible key) (found : cfg.find key = some (src,v))
    (array : v.slots?.isSome) (scalar : defaultEntries.lookup key ≠ some .emptyList)
    (fresh : src ≠ .env) :
    entry? cfg key = some (envName key,encodeList (cfg.values key)) := by
  have allowed : exportable key v = true := by
    cases v <;> simp [Value.slots?,exportable] at *
  have changed : (src != .env) = true := by cases src <;> first | rfl | contradiction
  simp [entry?,guard,accepted,found,allowed,array_distinct _ _ _ _ found array scalar,changed]

theorem same_shape {cfg inherited : Layers} {key : String}
    (same : sameSetting cfg inherited key) :
    arrayValue cfg key = arrayValue inherited key ∧ cfg.values key = inherited.values key := by
  simpa [sameSetting] using same

theorem cli_reset (cfg : Layers) (key : String) (v : Value)
    (accepted : eligible key) (found : cfg.find key = some (.cli,v))
    (allowed : exportable key v) (defaulted : isDefault cfg key (cfg.values key)) :
    (entry? cfg key).isSome = !sameSetting cfg (cfg.set .cli {}) key := by
  cases h : sameSetting cfg (cfg.set .cli {}) key <;>
    simp [entry?,guard,accepted,found,allowed,defaulted,h,show (Source.cli == Source.cli) = true from rfl]

theorem render_lookup (ctx : Context) (cfg : Layers) (paths : Paths) (npmBin name : String) :
    (apply ctx cfg paths npmBin).lookup name =
      ((fields ctx cfg paths npmBin).lookup name).map Value.render := by
  exact Edit.map_values_lookup _ _ _

theorem direct_lookup (ctx : Context) (cfg : Layers) (paths : Paths) (npmBin name : String)
    (v : Value) (explicit : (direct cfg).lookup name = some v) :
    (fields ctx cfg paths npmBin).lookup name = some v ∧
      (apply ctx cfg paths npmBin).lookup name = some v.render := by
  have known : name ∈ ["npm_config_npm_version","npm_config_node_gyp","NODE_OPTIONS","EDITOR"] := by
    obtain ⟨a,b,eq,_⟩ := List.lookup_eq_some_iff.mp explicit
    have h : (name,v) ∈ direct cfg := by simp [eq]
    simp [direct,Option.bind_eq_some_iff,guard] at h
    simp
    grind
  simp only [render_lookup,fields, Environment.ordered_lookup, assignments, List.reverse_append,
    List.reverse_reverse, List.lookup_append,explicit]
  simp at known
  rcases known with rfl | rfl | rfl | rfl <;> simp [strings, List.lookup]

theorem direct_gyp (ctx : Context) (cfg : Layers) (paths : Paths) (npmBin : String)
    (v : Value) (found : cfg.get "node-gyp" = some v) :
    (apply ctx cfg paths npmBin).lookup "npm_config_node_gyp" = some v.render :=
  (direct_lookup ctx cfg paths npmBin _ v (by simp [direct, found, List.lookup])).2

end Export
end Vnpm.Config
