import Vnpm.Archive.PackageGlob

namespace Vnpm.Archive.PackageGlob

theorem dot_ignored (xs ys : List String) :
    normalize (xs ++ "." :: ys) = normalize (xs ++ ys) := by
  simp only [normalize,List.foldl_append,List.foldl_cons]
  rfl

theorem parent_cancel (stack : List String) (part : String)
    (ordinary : part ≠ "**") (notParent : part ≠ "..") :
    reduce (part :: stack) ".." = stack := by
  simp [reduce,ordinary,notParent]

theorem keep_recursive (stack : List String) :
    reduce ("**" :: stack) ".." = ".." :: "**" :: stack := by
  rfl

theorem relative_boundary (base name value : String) (ok : relative base name = some value) :
    base = "" ∨ name = base ∨ name.startsWith (base ++ "/") = true := by
  simp [relative] at ok
  split at ok
  · simp_all
  · split at ok
    · simp_all
    · split at ok <;> simp_all

theorem no_file_for_dir (q : Query) (name : String) (h : q.dirsOnly) :
    q.test name false = false := by
  simp [Query.test,h]

theorem ascend_iff (q : Query) (dirs : Array String) (base : String) :
    base ∈ ascend dirs q ↔
      ∃ dir ∈ dirs, (dir ≠ "" ∧ q.test dir true) ∧ parent dir = base := by
  simp [ascend,and_assoc]

theorem resolve_source (dirs : Array String) (parts : List (List String)) (bases : List String)
    (base : String) (mem : base ∈ resolve dirs parts bases) :
    base ∈ bases ∨ ∃ dir ∈ dirs, dir ≠ "" ∧ parent dir = base := by
  induction parts generalizing bases with
  | nil => exact Or.inl mem
  | cons p ps ih =>
    cases bases with
    | nil => simp [resolve] at mem
    | cons a rest =>
      simp only [resolve] at mem
      rcases ih _ mem with h | h
      · obtain ⟨dir,member,⟨ne,_⟩,eq⟩ := (ascend_iff _ _ _).mp h
        exact Or.inr ⟨dir,member,ne,eq⟩
      · exact Or.inr h

theorem compiled_base (dirs : Array String) (pattern : String) (q : Query) (base : String)
    (inPatterns : q ∈ compile dirs pattern) (inside : base ∈ q.bases) :
    base = "" ∨ ∃ dir ∈ dirs, dir ≠ "" ∧ parent dir = base := by
  obtain ⟨raw,_,rfl⟩ := List.mem_map.mp inPatterns
  simp only [build,query] at inside
  simpa using resolve_source _ _ _ _ inside

end Vnpm.Archive.PackageGlob
