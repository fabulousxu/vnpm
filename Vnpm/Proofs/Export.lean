import Vnpm.Config.Export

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

end Export
end Vnpm.Config
