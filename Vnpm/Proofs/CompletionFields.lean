import Vnpm.Commands.CompletionFields

namespace Vnpm.Completion.Fields

theorem private_hidden (key : String) (hidden : key.startsWith "_" ∨ key.contains '.') :
    publicName key = false := by
  rcases hidden with hidden | dotted
  · simp only [publicName,hidden,Bool.not_true,Bool.false_and]
  · simp only [publicName,dotted,Bool.not_true,Bool.and_false]

theorem skip_key (p : Option String) (key : String) (value : Json) (rest : Json.Fields)
    (hidden : key.startsWith "_" ∨ key.contains '.') :
    objectFields p ((key,value) :: rest) = objectFields p rest := by
  rw [objectFields,private_hidden key hidden]
  simp

theorem null_aborts (p : Option String) (key : String) (rest : Json.Fields)
    (showKey : publicName key) : objectFields p ((key,.null) :: rest) = none := by
  rw [objectFields,showKey]
  simp [named]

theorem null_member (p : String) (i : Nat) (xs : List Json) :
    members p i (.null :: xs) = (members p (i+1) xs).map (indexed p i :: ·) := by
  rw [members] <;> simp
  cases members p (i+1) xs <;> rfl

theorem object_member (p : String) (i : Nat) (props : Json.Fields) (xs : List Json) :
    members p i (.obj props :: xs) = do
      let left ← objectFields (some p) props
      let right ← members p (i+1) xs
      return left ++ right := by
  rw [members]

theorem nested_member (p : String) (i : Nat) (items xs : List Json) :
    members p i (.arr items :: xs) = do
      let left ← numbered (some p) 0 items
      let right ← members p (i+1) xs
      return left ++ right := by
  rw [members]

theorem string_indices (p : String) (i : Nat) (versions : List String) :
    members p i (versions.map Json.str) =
      some ((List.range' i versions.length).map (indexed p)) := by
  induction versions generalizing i with
  | nil => simp [members]
  | cons v vs ih =>
    rw [List.map_cons,members,ih,List.length_cons,List.range'_succ] <;> simp

theorem version_indices (versions : List String) :
    named "versions" (.arr (versions.map Json.str)) =
      some ("versions" :: (List.range versions.length).map (indexed "versions")) := by
  rw [named,string_indices,List.range_eq_range']
  rfl

theorem version_perm {a b : List String} (same : a.Perm b) :
    named "versions" (.arr (a.map Json.str)) = named "versions" (.arr (b.map Json.str)) := by
  rw [version_indices,version_indices,same.length_eq]

theorem chosen (tags versions : Json) (tag : String) (key : Json)
    (present : Package.Query.property? tags tag = some key) :
    selected? tags versions tag = Package.Query.property? versions (Inspect.asString key) := by
  have defined : tags ≠ .null := by
    rintro rfl
    contradiction
  cases tags <;> first | contradiction | simp only [selected?,present,Option.map_some,Option.getD_some]

theorem fallback (tags versions : Json) (tag : String) (defined : tags ≠ .null)
    (missing : Package.Query.property? tags tag = none) :
    selected? tags versions tag = Package.Query.property? versions "undefined" := by
  cases tags <;> first | contradiction | simp only [selected?,missing,Option.map_none,Option.getD_none]

theorem bad_version (keys : List String) (v : String) (many : 1 < keys.length)
    (member : v ∈ keys) (bad : SemVer.parse v true = none) : comparable keys = false := by
  simp only [comparable, Nat.not_le_of_gt many,decide_false,Bool.false_or]
  exact List.all_eq_false.mpr ⟨v,member,by simp [bad]⟩

theorem document_parts (doc versions tags manifest : Json) (tag : String)
    (vs : doc.get? "versions" = some versions) (ts : doc.get? "dist-tags" = some tags)
    (choice : selected? tags versions tag = some manifest)
    (valid : comparable (versionKeys versions))
    (root extra : List String)
    (first : collect (doc.set "versions" (.arr ((versionKeys versions).map Json.str))) = some root)
    (second : collect manifest = some extra) :
    fromDocument doc tag = some (root ++ extra) := by
  simp [fromDocument,vs,ts,choice,valid,first,second]

theorem object_append (p : Option String) (a b : Json.Fields) :
    objectFields p (a ++ b) = (objectFields p a).bind fun first =>
      (objectFields p b).map (first ++ ·) := by
  induction a with
  | nil =>
    rw [List.nil_append,objectFields]
    cases objectFields p b <;> rfl
  | cons entry rest ih =>
    obtain ⟨key,value⟩ := entry
    simp only [List.cons_append,objectFields,ih]
    cases publicName key <;> cases named (child p key) value <;>
      cases objectFields p rest <;> cases objectFields p b <;> simp [List.append_assoc]

theorem public_null_failure (p : Option String) (a b : Json.Fields) (key : String)
    (visible : publicName key) :
    objectFields p (a ++ (key,.null) :: b) = none := by
  rw [object_append,null_aborts _ _ _ visible]
  cases objectFields p a <;> rfl

theorem document_valid (doc : Json) (tag : String) (names : List String)
    (ok : fromDocument doc tag = some names) :
    ∃ versions tags selected root extra,
      doc.get? "versions" = some versions ∧ doc.get? "dist-tags" = some tags ∧
      selected? tags versions tag = some selected ∧ comparable (versionKeys versions) ∧
      collect (doc.set "versions" (.arr ((versionKeys versions).map Json.str))) = some root ∧
      collect selected = some extra ∧ names = root ++ extra := by
  simp only [fromDocument,bind,Option.bind_eq_some_iff] at ok
  obtain ⟨versions,vs,tags,ts,selected,choice,ok⟩ := ok
  split at ok
  · contradiction
  · rename_i valid
    simp at valid
    simp [Option.bind_eq_some_iff] at ok
    obtain ⟨root,first,extra,second,eq⟩ := ok
    exact ⟨versions,tags,selected,root,extra,vs,ts,choice,valid,first,second,eq.symm⟩

end Vnpm.Completion.Fields
