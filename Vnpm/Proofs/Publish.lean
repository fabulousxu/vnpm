import Vnpm.Registry.Publish
import Vnpm.Proofs.Object

namespace Vnpm.Registry.Publish

open Package

theorem private_rejected (pkg : Json) (ctx : Spec.Context) (opts : Options)
    (h : Update.truthy (pkg.get "private") = true) :
    prepare ctx pkg opts = .error (privatePackage false) := by
  simp [prepare,publishable,h,Bind.bind,Except.bind]

theorem extensions_rejected (pkg : Json) (ctx : Spec.Context) (opts : Options) (present : Json)
    (publicPkg : Update.truthy (pkg.get "private") = false)
    (ext : pkg.get? "packageExtensions" = some present) :
    prepare ctx pkg opts = .error extensions := by
  simp [prepare,publishable,checkProject,publicPkg,ext,Bind.bind,Except.bind]

theorem stripped (pkg : Json) (opts : Options) (name version : String) :
    (patch pkg opts name version).get? "patchedDependencies" = none := by
  cases hv : opts.npmVersion <;> simp [patch,hv,Json.get_erase]

theorem prepared {pkg : Json} {ctx : Spec.Context} {opts : Options} {r : Release}
    (ok : prepare ctx pkg opts = .ok r) :
    SemVer.clean (pkg.text "version") = some r.version ∧ r.name ≠ "" ∧
    r.spec.request.name ≠ none ∧ r.manifest = patch pkg opts r.name r.version ∧
    (opts.access = .str "restricted" → r.spec.request.scope? ≠ none) := by
  unfold prepare at ok
  cases h : publishable pkg with
  | error _ => simp [h,Bind.bind,Except.bind] at ok
  | ok value =>
    cases value
    cases spec : resolve ctx pkg with
    | error _ => simp [h,spec,Bind.bind,Except.bind] at ok
    | ok s =>
      cases name : Fix.fixName (pkg.get "name") with
      | error _ => simp [h,spec,name,Except.mapError,Bind.bind,Except.bind] at ok
      | ok n =>
        simp only [h,spec,name,Except.mapError,Bind.bind,Except.bind] at ok
        split at ok
        · contradiction
        · rename_i named
          cases version : SemVer.clean (pkg.text "version") with
          | none => rw [version] at ok; contradiction
          | some v =>
            rw [version] at ok
            dsimp at ok
            split at ok
            · contradiction
            · rename_i access
              cases ok
              simp at named
              refine ⟨rfl,named.1,named.2,rfl,?_⟩
              intro restricted scope
              rw [restricted,scope] at access
              exact access (by decide)

theorem no_patches {pkg : Json} {ctx : Spec.Context} {opts : Options} {r : Release}
    (ok : prepare ctx pkg opts = .ok r) (bytes : Payload) (url : String) :
    (manifest r bytes url).get? "patchedDependencies" = none := by
  unfold manifest
  rw [Json.get_set_other (by decide),Json.get_set_other (by decide),(prepared ok).2.2.2.1,stripped]

theorem no_extensions {pkg : Json} {ctx : Spec.Context} {opts : Options} {r : Release}
    (ok : prepare ctx pkg opts = .ok r) (bytes : Payload) (url : String) :
    Update.truthy (pkg.get "private") = false ∧
    (manifest r bytes url).get? "packageExtensions" = none := by
  have hp : Update.truthy (pkg.get "private") = false := by
    cases priv : Update.truthy (pkg.get "private") with
    | false => rfl
    | true => rw [private_rejected pkg ctx opts priv] at ok; contradiction
  have he : pkg.get? "packageExtensions" = none := by
    cases ext : pkg.get? "packageExtensions" with
    | none => rfl
    | some v => rw [extensions_rejected pkg ctx opts v hp ext] at ok; contradiction
  refine ⟨hp,?_⟩
  unfold manifest
  rw [Json.get_set_other (by decide),Json.get_set_other (by decide),(prepared ok).2.2.2.1]
  cases hv : opts.npmVersion <;> simp [patch,hv]
  all_goals
    rw [Json.get_erase_other (by decide)]
    repeat rw [Json.get_set_other (by decide)]
    exact he

theorem hashes (old : Json) (bytes : Payload) (url : String) :
    (dist old bytes url).get? "integrity" = some (.str bytes.integrity) ∧
    (dist old bytes url).get? "shasum" = some (.str bytes.shasum) ∧
    (dist old bytes url).get? "tarball" = some (.str url) := by
  unfold dist
  refine ⟨?_,?_,Json.get_set ..⟩
  · rw [Json.get_set_other (by decide),Json.get_set_other (by decide),Json.get_set]
  · rw [Json.get_set_other (by decide),Json.get_set]

theorem package_id (r : Release) (bytes : Payload) (url : String) :
    (manifest r bytes url).get? "_id" = some (.str (r.name ++ "@" ++ r.version)) ∧
    (manifest r bytes url).get? "dist" = some (dist (r.manifest.get "dist") bytes url) := by
  unfold manifest
  refine ⟨?_,Json.get_set ..⟩
  rw [Json.get_set_other (by decide),Json.get_set]
  rfl

theorem bytes_attached (r : Release) (access : Json) (bytes : Payload) (url : String) :
    (metadata r access bytes url).get? "_attachments" =
      some (.obj [(r.filename,attachment bytes.data)]) ∧
    (metadata r access bytes url).get? "versions" =
      some (.obj [(r.version,manifest r bytes url)]) := by
  unfold metadata
  cases h : r.manifest.get? "description" <;> exact ⟨rfl,rfl⟩

theorem attachment_content (data : ByteArray) :
    (attachment data).get? "data" = some (.str (Binary.base64 data)) ∧
    (attachment data).get? "length" = some (.num data.size) := ⟨rfl,rfl⟩

theorem preview (stage : Bool) (r : Release) (doc : Json) :
    request stage true r doc = none := by simp [request]

theorem destination {stage dry : Bool} {r : Release} {doc : Json} {op : Request}
    (ok : request stage dry r doc = some op) :
    dry = false ∧ op.change.data = some doc.render.toUTF8 ∧
    op.path = (if stage then "/-/stage/package/" else "") ++ r.spec.request.escapedName?.getD "undefined" ∧
    op.change.method = (if stage then .post else .put) := by
  cases dry <;> cases stage <;> simp [request] at ok
  all_goals subst op; simp [Submit.json,requestPath]

end Vnpm.Registry.Publish
