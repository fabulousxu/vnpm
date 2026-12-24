import Vnpm.Lifecycle.Environment
import Vnpm.Proofs.OrderedEnv

namespace Vnpm.Runtime.TreeScripts

theorem not_path (s : String) (length : s.toList.length ≠ 4) : s.toLower ≠ "path" := by
  intro eq
  have h := congrArg (fun v => v.toList.length) eq
  simp only [String.toLower, String.toList_map, List.length_map] at h
  exact length h

end Vnpm.Runtime.TreeScripts

namespace Vnpm.Lifecycle

open Config

theorem path_key (k : String) : pathKey k = (k.toLower == "path") := by
  by_cases len : k.length = 4
  · simp [pathKey,len]
  have ne := Runtime.TreeScripts.not_path k (by simpa only [String.length_toList] using len)
  simp [pathKey, ne]

theorem path_keys (env : Environment) (paths : List String) :
    (prependPath env paths).map Prod.fst = env.map Prod.fst := by
  simp [prependPath, Function.comp_def]

theorem prepend_lookup (env : Environment) (paths : List String) (key : String)
    (unrelated : key.toLower ≠ "path") :
    (prependPath env paths).lookup key = env.lookup key := by
  simp only [prependPath]
  generalize String.intercalate ":" (paths ++ _) = replacement
  induction env with
  | nil => rfl
  | cons p rest ih =>
    rcases p with ⟨k,v⟩
    by_cases e : key = k
    · subst k; simp [path_key, unrelated]
    · simp only [List.map_cons, List.lookup_cons, beq_eq_false_iff_ne.mpr e, ih]

namespace Invocation

theorem keys (inv : Invocation) (root : String) (base : Environment) (dirs : List String) :
    (inv.withPaths root base dirs).map Prod.fst =
      ((base ++ inv.assignments root).map Prod.fst).eraseDups := by
  rw [withPaths, path_keys, Environment.ordered_keys]

theorem unique (inv : Invocation) (root : String) (base : Environment) (dirs : List String) :
    ((inv.withPaths root base dirs).map Prod.fst).Nodup := by
  rw [withPaths, path_keys]
  exact Environment.ordered_nodup _ _

theorem value (inv : Invocation) (root : String) (base : Environment) (dirs : List String)
    (key : String) (other : key.toLower ≠ "path") :
    (inv.withPaths root base dirs).lookup key =
      ((inv.assignments root).reverse.lookup key).or (base.lookup key) := by
  rw [withPaths, prepend_lookup _ _ _ other, Environment.ordered_lookup]

theorem fixed (inv : Invocation) (root : String) (base : Environment) (dirs : List String) :
    let actual := inv.withPaths root base dirs
    actual.lookup "npm_lifecycle_event" = some inv.event ∧
    actual.lookup "npm_lifecycle_script" = some inv.script ∧
    actual.lookup "npm_package_json" = some (Path.absolute inv.dir "package.json") ∧
    actual.lookup "npm_config_node_gyp" =
      some (Path.absolute root "node_modules/node-gyp/bin/node-gyp.js") := by
  dsimp only
  rw [value _ _ _ _ _ (Runtime.TreeScripts.not_path _ (by decide)), value _ _ _ _ _ (Runtime.TreeScripts.not_path _ (by decide)),
    value _ _ _ _ _ (Runtime.TreeScripts.not_path _ (by decide)), value _ _ _ _ _ (Runtime.TreeScripts.not_path _ (by decide))]
  simp [assignments, List.lookup]

end Invocation

end Vnpm.Lifecycle
