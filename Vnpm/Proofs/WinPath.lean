import Vnpm.Config.Input
import Vnpm.Proofs.ConfigPrefix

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
  simp [directory, absoluteDirectory, gather_fixed before args root volume, root, volume]

theorem resolve_fixed (cwd other : String) (env env' : Drives) (before args : List String)
    (root : (gather args).rooted) (volume : (gather args).device.isEmpty = false) :
    resolve cwd env (before ++ args) = resolve other env' args := by
  simp [resolve, gather_fixed before args root volume, volume, remainsRelative, root, absoluteDirectory]

theorem directory_device (cwd : String) (env : Drives) (args : List String)
    (volume : (gather args).device.isEmpty = false) :
    (directory cwd env args).device = (gather args).device := by
  unfold directory absoluteDirectory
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
  simp [directory,absoluteDirectory,gather,valid,Input.prepend,fallback,drivePath,Path.push,nonempty,dot,up]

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
  have usual : absolute (paths.base global) "node_modules" =
      (directory (paths.base global) [] ["node_modules"]).render := by
    simp [absolute,resolve,directory,remainsRelative,currentOnly,gather,parsed,Input.prepend]
  simp [Paths.modulesFor, Path.resolveOn, usual, h]

theorem drive_root (cwd : String) (env : Drives) (device : String) (suffix : Input)
    (selected : suffix.device = device) (other : (parse cwd).device.toLower ≠ device.toLower)
    (volume : device.isEmpty = false) (hasCwd : (parse cwd).device.isEmpty = false)
    (absent : env.find? (fun p => p.1.toLower == "=" ++ device.toLower) = none)
    (relative : suffix.rooted = false) :
    suffix.prepend (fallback cwd env device) = {suffix with rooted := true} := by
  simp [fallback,drivePath,volume,absent,hasCwd,other,Input.prepend,selected,relative]

theorem no_drive_path (cwd : String) (env : Drives) (device : String)
    (absent : env.find? (fun p => p.1.toLower == "=" ++ device.toLower) = none) :
    drivePath cwd env device = cwd := by
  simp [drivePath,absent]

theorem matching_drive_path (cwd : String) (env : Drives) (device key path : String)
    (volume : device.isEmpty = false) (valid : path.isEmpty = false)
    (found : env.find? (fun p => p.1.toLower == "=" ++ device.toLower) = some (key,path)) :
    drivePath cwd env device = path := by
  simp [drivePath,volume,found,valid]

theorem relative_iff (cwd : String) (env : Drives) (suffix : Input) :
    remainsRelative cwd env suffix ↔
      let path := drivePath cwd env suffix.device
      suffix.rooted = false ∧ suffix.device.isEmpty = false ∧
      (parse path).device.isEmpty = false ∧
      (parse path).device.toLower ≠ suffix.device.toLower ∧ path.toList[2]? ≠ some '\\' := by
  simp [remainsRelative,and_assoc]

theorem same_drive_absolute (cwd : String) (env : Drives) (args : List String)
    (volume : (gather args).device.isEmpty = false)
    (same : (parse (drivePath cwd env (gather args).device)).device.toLower = (gather args).device.toLower) :
    resolve cwd env args = (directory cwd env args).render := by
  simp [resolve,remainsRelative,volume,same,directory]

theorem relative_replay (suffix : Input) (base : List String) :
    (relativeParts suffix).foldl Path.push base = suffix.parts.foldl Path.push base :=
  Path.stage_relative suffix.parts base

theorem drive_relative (cwd : String) (env : Drives) (args : List String)
    (free : remainsRelative cwd env (gather args)) :
    resolve cwd env args =
      (gather args).device ++ String.intercalate "\\" (relativeParts (gather args)) := by
  obtain ⟨_,volume,_⟩ := (relative_iff ..).mp free
  simp [resolve,free,volume]

theorem no_args (cwd : String) (env : Drives) :
    resolve cwd env [] = cwd.replace "/" "\\" := by
  simp [resolve,gather,currentOnly]

theorem parent_prefix (s : String) (notDot : parent s ≠ ".") :
    (parent s).toList <+: s.toList := by
  by_cases h : parentWidth s.toList = 0
  · exact (notDot (by simp [parent,h])).elim
  · simp only [parent,beq_iff_eq,h,ite_false,String.toList_ofList]
    exact List.take_prefix _ _

theorem parent_preserves_root (s : String) :
    (parent s).toList.take (rootWidth s.toList) = s.toList.take (rootWidth s.toList) := by
  simp only [parent]
  split
  · rename_i zero
    have h : rootWidth s.toList = 0 := by
      simp only [beq_iff_eq,parentWidth,Nat.add_eq_zero_iff] at zero
      exact zero.1
    simp [h]
  · rw [String.toList_ofList,List.take_take,Nat.min_eq_left]
    exact Nat.le_add_right _ _

theorem ancestors_first (s : String) : (ancestors s).head? = some s := by
  rw [ancestors]
  split <;> rfl

theorem ancestors_nonempty (s : String) : ancestors s ≠ [] := by
  intro h
  have := ancestors_first s
  simp [h] at this

theorem ancestors_stop (s : String) :
    ∃ final, (ancestors s).getLast? = some final ∧ parent final = final := by
  induction s using ancestors.induct with
  | case1 s fixed => exact ⟨s,by rw [ancestors,dite_eq_left fixed]; rfl,fixed⟩
  | case2 s ne ih =>
    rw [ancestors,dite_eq_right ne,List.getLast?_cons_of_ne_nil (ancestors_nonempty _)]
    exact ih

theorem ancestors_progress (s : String) :
    (∀ x ∈ ancestors s, distance x ≤ distance s) ∧
    (ancestors s).Pairwise (fun x y => distance y < distance x) := by
  induction s using ancestors.induct with
  | case1 s fixed => rw [ancestors,dite_eq_left fixed]; simp
  | case2 s ne ih =>
    have lt := parent_decreases s ne
    rw [ancestors,dite_eq_right ne,List.pairwise_cons]
    have bound := fun x (h : x ∈ ancestors (parent s)) => Nat.lt_of_le_of_lt (ih.1 x h) lt
    refine ⟨?_,bound,ih.2⟩
    intro x h
    rcases List.mem_cons.mp h with rfl | earlier
    · exact Nat.le_refl _
    · exact Nat.le_of_lt (bound _ earlier)

theorem ancestors_unique (s : String) : (ancestors s).Nodup :=
  (ancestors_progress s).2.imp (by
    intro x y lt eq
    subst y
    exact Nat.lt_irrefl _ lt)

theorem ancestors_bound (s : String) : (ancestors s).length ≤ distance s + 1 := by
  induction s using ancestors.induct with
  | case1 s fixed => rw [ancestors,dite_eq_left fixed]; simp
  | case2 s ne ih =>
    rw [ancestors,dite_eq_right ne,List.length_cons]
    have := parent_decreases s ne
    omega

end Vnpm.Config.WinPath
