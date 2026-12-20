import Vnpm.Archive.Publication

namespace Vnpm.Archive.Publication

open Package Registry

theorem selected {entries : List Entry} {name : String} {file : Entry}
    (found : entry entries name = some file) :
    file ∈ entries ∧ file.directory = false ∧ file.path.text = name := by
  exact ⟨List.mem_reverse.mp (List.mem_of_find?_eq_some found),by simpa using List.find?_some found⟩

theorem sourced {entries : List Entry} {name value : String}
    (found : text entries name = some value) :
    ∃ file ∈ entries, file.directory = false ∧ file.path.text = name ∧ value = Utf8.decode file.bytes := by
  obtain ⟨file,picked,rfl⟩ := Option.map_eq_some_iff.mp found
  obtain ⟨mem,ty,path⟩ := selected picked
  exact ⟨file,mem,ty,path,rfl⟩

theorem decoded {entries : List Entry} {pkg : Json} (ok : raw entries = .ok pkg) :
    ∃ file ∈ entries, file.directory = false ∧ file.path.text = "package.json" ∧
      ∃ s, String.fromUTF8? file.bytes = some s ∧ Json.parseFile s = .ok pkg := by
  cases file : entry entries "package.json" with
  | none => simp [raw,file] at ok
  | some e =>
    obtain ⟨mem,ty,path⟩ := selected file
    cases input : String.fromUTF8? e.bytes with
    | none => simp [raw,file,input] at ok
    | some s => exact ⟨e,mem,ty,path,s,input,by simpa [raw,file,input] using ok⟩

theorem ambiguous_rejected {entries : List Entry} (count : (manifests entries).length ≠ 1)
    (r : Publish.Release) (opts : Publish.Options) (bytes : Publish.Payload) :
    body entries r opts bytes = .error ambiguous := by
  simp [body,check,count,Bind.bind,Except.bind]

theorem accepted {entries : List Entry} {r : Publish.Release} {opts : Publish.Options}
    {bytes : Publish.Payload} {doc : Json} (ok : body entries r opts bytes = .ok doc) :
    (manifests entries).length = 1 ∧
      (∃ pkg, raw entries = .ok pkg ∧ Publish.publishable pkg = .ok ()) ∧
      Publish.body r opts bytes = .ok doc := by
  by_cases count : (manifests entries).length = 1
  · cases input : raw entries with
    | error e => simp [body,check,count,input,Except.mapError,Bind.bind,Except.bind] at ok
    | ok pkg =>
      cases pass : Publish.publishable pkg with
      | error e => simp [body,check,count,input,pass,Except.mapError,Bind.bind,Except.bind] at ok
      | ok u =>
        cases u
        exact ⟨count,⟨pkg,rfl,pass⟩,
          by simpa [body,check,count,input,pass,Except.mapError,Bind.bind,Except.bind] using ok⟩
  · rw [ambiguous_rejected count] at ok
    contradiction

theorem public_only {entries : List Entry} {r : Publish.Release} {opts : Publish.Options}
    {bytes : Publish.Payload} {doc : Json} (ok : body entries r opts bytes = .ok doc) :
    ∃ pkg, raw entries = .ok pkg ∧ Update.truthy (pkg.get "private") = false ∧
      pkg.get? "packageExtensions" = none := by
  obtain ⟨pkg,eq,valid⟩ := (accepted ok).2.1
  refine ⟨pkg,eq,?_⟩
  cases hidden : Update.truthy (pkg.get "private") with
  | true => simp [Publish.publishable,hidden] at valid
  | false =>
    cases policy : pkg.get? "packageExtensions" with
    | none => exact ⟨rfl,rfl⟩
    | some _ => simp [Publish.publishable,Publish.checkProject,hidden,policy] at valid

end Vnpm.Archive.Publication
