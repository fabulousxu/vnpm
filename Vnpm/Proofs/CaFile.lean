import Vnpm.CLI.Dispatch

namespace Vnpm.Runtime.CaFile

open Config

theorem missing (path file details : String) (errno : UInt32) :
    failure path (.noFileOrDirectory file errno details) = none := by
  rfl

theorem not_directory (path details : String) (file : Option String) :
    failure path (.inappropriateType file 20 details) =
      some ⟨s!"ENOTDIR: not a directory, open '{path}'", "ENOTDIR"⟩ := by
  rfl

theorem link_loop (path details : String) (file : Option String) :
    failure path (.invalidArgument file 40 details) =
      some ⟨s!"ELOOP: too many symbolic links encountered, open '{path}'", "ELOOP"⟩ := by
  rfl

theorem attach_preserves (layer : Layer) (issue : Option SetupIssue) :
    (attach layer issue).bindings = layer.bindings ∧
    (attach layer issue).raw = layer.raw ∧ (attach layer issue).caFileIssue = issue := by
  exact ⟨rfl,rfl,rfl⟩

end Vnpm.Runtime.CaFile

namespace Vnpm.Config.Dependencies

theorem ca_path (cfg : Layers) (src : Source) (path : String) (keys : List String)
    (read : cfg.find "cafile" = some (src,.text path)) (nonempty : path.isEmpty = false) :
    fieldFailure cfg keys "cafile" = (cfg.atSource src).caFileIssue := by
  simp [fieldFailure,Layers.get,read,Value.truthy,nonempty,guard]

theorem ca_readable (cfg : Layers) (src : Source) (path : String) (keys : List String)
    (read : cfg.find "cafile" = some (src,.text path))
    (clean : (cfg.atSource src).caFileIssue = none) :
    fieldFailure cfg keys "cafile" = none := by
  cases blank : path.isEmpty <;> simp [fieldFailure,Layers.get,read,Value.truthy,blank,clean,guard]

theorem ca_path_first (cfg : Layers) (src : Source) (path : String)
    (steps : List Action) (rest : List String) (issue : SetupIssue)
    (read : cfg.find "cafile" = some (src,.text path)) (nonempty : path.isEmpty = false)
    (observed : (cfg.atSource src).caFileIssue = some issue) :
    sourceFailure cfg steps ("cafile" :: rest) = some issue := by
  let keys := "cafile" :: rest
  have found (agent deps : Option String) :
      optionFailure cfg keys agent deps "cafile" = some issue := by
    exact (ca_path cfg src path keys read nonempty).trans observed
  unfold sourceFailure
  rw [List.findSome?_cons, found]

end Vnpm.Config.Dependencies

namespace Vnpm.Config.SetupIssue

theorem plain_exit (message : String) : (plain message).exitCode = 1 := by rfl

theorem type_exit (name : String) (value : Value) (file : Bool) :
    (pathType name value file).exitCode = 1 := by rfl

theorem file_exit (msg code : String) (errno : Nat)
    (pair : (code,errno) ∈ [("EACCES",13),("ENOTDIR",20),("EISDIR",21),
      ("ENAMETOOLONG",36),("ELOOP",40)]) :
    (SetupIssue.mk msg code).exitCode = (256 - errno).toUInt32 := by
  simp only [List.mem_cons, List.not_mem_nil, or_false, Prod.mk.injEq] at pair
  rcases pair with (⟨rfl,rfl⟩ | ⟨rfl,rfl⟩ | ⟨rfl,rfl⟩ | ⟨rfl,rfl⟩ | ⟨rfl,rfl⟩) <;> rfl

end Vnpm.Config.SetupIssue

namespace Vnpm.CLI

open Config

theorem flatten_result (loaded : Runtime.Loaded) (args : Argv) (msg : String)
    (exported : exportIssue loaded.exportConfig = none)
    (failed : loaded.config.flattenFailure = some msg) :
    prepare loaded args = { action := .done {
      exitCode := (SetupIssue.mk msg loaded.config.flattenCode).exitCode
      stdout := if loaded.config.flag "json" then jsonError loaded.config.flattenCode msg else "" } } := by
  obtain ⟨issue,found,result⟩ := failed_flatten_stops loaded args msg failed
  simp [setupFailure,exported,failed] at found
  subst issue
  exact result

end Vnpm.CLI
