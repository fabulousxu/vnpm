import Vnpm.Proofs.Relative
import Vnpm.Api.Hook
import Vnpm.Api.Version
import Vnpm.Proofs.TreeScripts
import Vnpm.Proofs.Lifecycle

namespace Vnpm.Api.Hook

open Config Lifecycle

theorem only_path {fields : Json.Fields} {k v : String} (mem : (k,v) ∈ pathEnv fields) :
    k.toLower = "path" ∧ (k,Json.str v) ∈ fields := by
  obtain ⟨⟨key,value⟩,member,eqn⟩ := List.mem_filterMap.mp mem
  simp only at eqn
  split at eqn
  · rename_i isPath
    cases value <;> simp [Json.string?] at eqn
    obtain ⟨rfl,rfl⟩ := eqn
    exact ⟨beq_iff_eq.mp isPath, member⟩
  · contradiction

theorem irrelevant_key (k : String) (h : k.toLower ≠ "path") (value : Json) (rest : Json.Fields) :
    pathEnv ((k,value)::rest) = pathEnv rest := by simp [pathEnv,h]

theorem directory_count (cwd : String) (parents : List String) :
    (directories cwd parents).length = parents.length := by simp [directories]

theorem first_bin (cwd path : String) (parents : List String) :
    (directories cwd (path :: parents)).head? =
      some (Path.absolute (Path.absolute cwd path) "node_modules/.bin") := by
  rfl

theorem fixed_fields (root cwd : String) (parents : List String) (inherited : Json.Fields)
    (inv : Invocation) :
    let actual := build root cwd parents inherited inv
    actual.lookup "npm_lifecycle_event" = some inv.event ∧
    actual.lookup "npm_lifecycle_script" = some inv.script ∧
    actual.lookup "npm_package_json" = some (Path.absolute inv.dir "package.json") ∧
    actual.lookup "npm_config_node_gyp" =
      some (Path.absolute root "node_modules/node-gyp/bin/node-gyp.js") := by
  have a : "npm_lifecycle_event".toLower ≠ "path" := Runtime.TreeScripts.not_path _ (by decide)
  have b : "npm_lifecycle_script".toLower ≠ "path" := Runtime.TreeScripts.not_path _ (by decide)
  have c : "npm_package_json".toLower ≠ "path" := Runtime.TreeScripts.not_path _ (by decide)
  have d : "npm_config_node_gyp".toLower ≠ "path" := Runtime.TreeScripts.not_path _ (by decide)
  simp [build, Invocation.withPaths, prependPath,Environment.overlay,Environment.set,List.lookup,a,b,c,d]

theorem package_projection (root cwd : String) (parents : List String) (inherited : Json.Fields)
    (inv : Invocation) (other : Json) (h : ∀ key ∈ packageKeys, inv.pkg.get? key = other.get? key) :
    build root cwd parents inherited inv =
      build root cwd parents inherited {inv with pkg := other} := by
  simp [build,Invocation.withPaths,package_fields h]

theorem resolve_twice (cwd base path : String) :
    Path.absolute cwd (Path.absolute base path) = Path.absolute base path := by
  have slash : (Path.absolute base path).startsWith '/' = true := by
    rw [Path.absolute, String.startsWith_char_eq_head?, String.toList_append]
    rfl
  have h := Path.absolute_normalized base path
  conv at h => lhs; rw [Path.absolute]
  conv => lhs; rw [Path.absolute]
  simp only [slash, ↓reduceIte] at h ⊢
  exact h

theorem ancestor_absolute (cwd path : String) :
    ∀ dir ∈ Path.ancestors path, Path.absolute cwd dir = dir := by
  suffices ∀ (parts prior : List String), (∀ d ∈ prior, Path.absolute cwd d = d) →
      ∀ dir ∈ parts.foldl (fun dirs name => Path.absolute (dirs.headD "/") name :: dirs) prior,
        Path.absolute cwd dir = dir from
    this (Path.components path) ["/"] (by
      intro d member
      obtain rfl : d = "/" := by simpa using member
      rw [Path.absolute]
      simp only [show "/".startsWith '/' = true from rfl, ↓reduceIte]
      rw [Path.components, Path.sections, String.toList_split_char]
      rfl)
  intro parts
  induction parts with
  | nil => exact fun _ h => h
  | cons name rest ih =>
    intro prior good
    apply ih
    intro d hd
    rcases List.mem_cons.mp hd with rfl|mem
    · apply resolve_twice
    · exact good d mem

theorem cli_env (root cwd : String) (fields : Json.Fields) (inv : Invocation) :
    build root cwd (Path.ancestors inv.dir) fields inv = inv.env root (pathEnv fields) := by
  have dirs : directories cwd (Path.ancestors inv.dir) = binDirectories inv.dir := by
    apply List.map_congr_left
    intro d hd
    rw [ancestor_absolute cwd _ d hd]
  rw [build,dirs,Invocation.env]

theorem empty_path (root cwd : String) (parents : List Json) (fields : Json.Fields)
    (event cmd : String) (pkg : Json) :
    plan (.arr [.str root,.str cwd,.arr (.str "" :: parents),.obj fields,.str event,.str cmd,pkg]) =
      .error invalid := by rfl

end Vnpm.Api.Hook

namespace Vnpm.Api.Version

theorem preserved_args (args : List String) :
    inspect (strings args) = .ok (strings ("--no-replace-objects" :: args)) := by
  have all : (args.map Json.str).all (·.string?.isSome) = true := by
    simp [List.all_eq_true,Json.string?]
  have retained : (args.map Json.str).filterMap Json.string? = args := by
    clear all
    induction args <;> simp_all [Json.string?]
  unfold strings
  rw [inspect, ite_eq_left all, retained, Package.GitPlan.invoke]
  rfl

theorem probe (request : String) (args : Json)
    (ok : inspect (.str request) = .ok args) :
    request = "describe" ∧ args = strings Package.GitPlan.describe ∨
    request = "status" ∧ args = strings Package.GitPlan.status := by
  unfold inspect at ok
  split at ok <;> simp_all

end Vnpm.Api.Version
