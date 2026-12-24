import Vnpm.Config.Input

namespace Vnpm.Config.WinPath

theorem Input.fixed (p q : Input) (root : p.rooted) (volume : p.device.isEmpty = false) :
    p.prepend q = p := by
  unfold prepend
  split <;> simp [volume,root]
  rw [← root]

theorem Input.preserve_device (p q : Input) (volume : p.device.isEmpty = false) :
    (p.prepend q).device = p.device := by
  unfold prepend
  split
  · rfl
  · simp [volume]
    split <;> rfl

theorem Input.foreign_device (p q : Input) (volume : p.device.isEmpty = false)
    (other : q.device.isEmpty = false) (ne : q.device.toLower ≠ p.device.toLower) :
    p.prepend q = p := by
  simp [prepend, volume, other, ne]

theorem gather_fixed (before args : List String) (root : (gather args).rooted)
    (volume : (gather args).device.isEmpty = false) :
    gather (before ++ args) = gather args := by
  induction before with
  | nil => rfl
  | cons a as ih =>
    rw [List.cons_append]
    change (if a.isEmpty then gather (as ++ args) else (gather (as ++ args)).prepend (parse a)) = _
    simp [ih, Input.fixed _ _ root volume]

theorem directory_fixed (cwd : String) (env : Drives) (before args : List String)
    (root : (gather args).rooted) (volume : (gather args).device.isEmpty = false) :
    directory cwd env (before ++ args) =
      ⟨(gather args).device, ((gather args).parts.foldl Path.push []).reverse⟩ := by
  simp [directory, gather_fixed before args root volume, root, volume]

theorem resolve_fixed (cwd other : String) (env env' : Drives) (before args : List String)
    (root : (gather args).rooted) (volume : (gather args).device.isEmpty = false) :
    resolve cwd env (before ++ args) = resolve other env' args := by
  rw [resolve, resolve, directory_fixed _ _ _ _ root volume]
  exact congrArg Directory.render (directory_fixed other env' [] args root volume).symm

theorem directory_device (cwd : String) (env : Drives) (args : List String)
    (volume : (gather args).device.isEmpty = false) :
    (directory cwd env args).device = (gather args).device := by
  unfold directory
  dsimp only
  split
  · rfl
  · exact Input.preserve_device _ _ volume

def reduced (parts : List String) := ∀ p ∈ parts, p ≠ "" ∧ p ≠ "." ∧ p ≠ ".."

theorem fold_reduced (parts stack : List String) (ok : reduced stack) :
    reduced (parts.foldl Path.push stack) := by
  induction parts generalizing stack with
  | nil => exact ok
  | cons p ps ih =>
    rw [List.foldl_cons]
    apply ih
    unfold Path.push
    split
    · exact ok
    split
    · exact fun x mem => ok x (List.mem_of_mem_tail mem)
    · rename_i a b
      simp at a b
      exact List.forall_mem_cons.mpr ⟨⟨a.1,a.2,b⟩,ok⟩

theorem directory_reduced (cwd : String) (env : Drives) (args : List String) :
    reduced (directory cwd env args).parts := by
  intro p mem
  exact fold_reduced _ [] (by simp [reduced]) p (List.mem_reverse.mp mem)

theorem append_component (cwd : String) (item : String) (valid : parse item = ⟨"",false,[item]⟩)
    (nonempty : item ≠ "") (dot : item ≠ ".") (up : item ≠ "..") :
    directory cwd [] [item] =
      {directory cwd [] [] with parts := (directory cwd [] []).parts ++ [item]} := by
  simp [directory,gather,valid,Input.prepend,fallback,Path.push,nonempty,dot,up]

theorem modules_direct (paths : Paths) (global : Bool) :
    paths.modulesFor true global =
      let d := directory (paths.base global) [] []
      ({d with parts := d.parts ++ ["node_modules"]} : Directory).render := by
  have parsed : parse "node_modules" = ⟨"",false,["node_modules"]⟩ := by
    have simple : "node_modules".map forward = "node_modules" := by
      rw [← String.toList_inj, String.toList_map]
      rfl
    have parts : sections "node_modules" = ["node_modules"] := by
      rw [sections, String.toList_split_char]
      rfl
    simp only [parse, simple, parts, String.startsWith_char_eq_head?]
    rfl
  have h := append_component (paths.base global) "node_modules" parsed (by decide) (by decide) (by decide)
  simp [Paths.modulesFor, Path.resolveOn, absolute, resolve, h]

theorem drive_root (cwd : String) (env : Drives) (device : String) (suffix : Input)
    (selected : suffix.device = device) (other : (parse cwd).device.toLower ≠ device.toLower)
    (volume : device.isEmpty = false) (hasCwd : (parse cwd).device.isEmpty = false)
    (absent : env.find? (fun p => p.1.toLower == "=" ++ device.toLower) = none)
    (relative : suffix.rooted = false) :
    suffix.prepend (fallback cwd env device) = {suffix with rooted := true} := by
  simp [fallback,volume,absent,hasCwd,other,Input.prepend,selected,relative]

end Vnpm.Config.WinPath
