import Vnpm.Commands.PackageUrl

namespace Vnpm.Package.Url

open Update Repository

theorem explicit {m : Type → Type} [Monad m] (first : String) (more : List String)
    (ws : Bool) (select : Unit → m (List String)) :
    requests (first :: more) ws select = pure (first :: more) := by
  simp [requests]

theorem by_workspace {m : Type → Type} [Monad m] (select : Unit → m (List String)) :
    requests [] true select = select () ∧ requests [] false select = pure ["."] := by
  simp [requests]

theorem contact (id : String) (pkg : Json) (url : String)
    (h : issues (pkg.get "bugs") = some url) :
    resolve .bugs id pkg = .ok url := by
  simp [resolve,h]

theorem issue_url (obj : Json) (h : truthy obj = true) (notString : obj.string? = none)
    (url : truthy (obj.get "url") = true) :
    issues obj = some (Inspect.asString (obj.get "url")) := by
  cases obj <;> simp [issues,h,url,Json.string?,guard] at *

theorem issue_email (obj : Json) (h : truthy obj = true) (notString : obj.string? = none)
    (missing : truthy (obj.get "url") = false) (email : truthy (obj.get "email") = true) :
    issues obj = some ("mailto:" ++ Inspect.asString (obj.get "email")) := by
  cases obj <;> simp [issues,h,missing,email,Json.string?,guard] at *

theorem homepage (id : String) (pkg : Json) (h : truthy (pkg.get "homepage") = true) :
    resolve .docs id pkg = .ok (Inspect.asString (pkg.get "homepage")) := by
  simp [resolve,h]

theorem fallback (id : String) (pkg : Json) (h : (repository pkg).bind hosted = none)
    (bugs : issues (pkg.get "bugs") = none) (docs : truthy (pkg.get "homepage") = false) :
    resolve .bugs id pkg = .ok (website pkg) ∧ resolve .docs id pkg = .ok (website pkg) := by
  simp [resolve,h,bugs,docs]

theorem missing (id : String) (pkg : Json) (h : repository pkg = none) :
    resolve .repo id pkg = .error ⟨id,"no repository"⟩ := by
  simp [resolve,browseRepo,h,throw]
  rfl

theorem found (id : String) (pkg : Json) (url : String) (h : resolve .repo id pkg = .ok url) :
    ∃ raw, repository pkg = some raw ∧
      ((∃ r, hosted raw = some r ∧
        url = (((pkg.get "repository").get "directory").string?.map (directory r)).getD (browse r)) ∨
       (hosted raw = none ∧ unknown raw = some url)) := by
  cases hr : repository pkg <;> simp [resolve,browseRepo,hr,throw] at h
  next raw =>
    refine ⟨raw,rfl,?_⟩
    cases hg : hosted raw with
    | none =>
      cases hu : unknown raw <;> simp [hg,hu,pure,Except.pure] at h
      subst url
      exact .inr ⟨rfl,rfl⟩
    | some r =>
      refine .inl ⟨r,rfl,?_⟩
      cases hd : ((pkg.get "repository").get "directory").string? <;>
        simp [hg,hd,pure,Except.pure] at h ⊢ <;> exact h.symm

theorem hosted_no_auth (repo : Hosted.Repo) (auth path : String) :
    let updated := {repo with auth}
    browse updated = browse repo ∧ directory updated path = directory repo path ∧
    docsUrl updated = docsUrl repo ∧ bugsUrl updated = bugsUrl repo :=
  ⟨rfl,rfl,rfl,rfl⟩

end Vnpm.Package.Url

namespace Vnpm.Runtime

open CLI Config

theorem validated_browser (v : Value) :
    Validation.validateBrowser v = .null ∨ ∃ b, Validation.validateBrowser v = .flag b := by
  unfold Validation.validateBrowser
  split <;> simp

theorem project_viewer (cfg : Layers) (v : String)
    (h : cfg.find "browser" = some (.project,.text v)) : browserProgram cfg = none := by
  simp [browserProgram,Layers.get,h,guard]

variable {m : Type → Type} [Monad m] (cfg : Layers) (url label : String)
    (launch : String → String → m Result)

theorem disabled_browser (h : cfg.get "browser" = some (.flag false)) :
    routeURL cfg url label launch = pure (showURL cfg (encodeURL url) label) := by
  have disabled : browserProgram cfg = none := by
    simp [browserProgram,h,guard]
  simp [routeURL,disabled]

theorem invalid_browser_url {prog : String} (enabled : browserProgram cfg = some prog)
    (invalid : (Config.url? (encodeURL url)).any
      (fun u => u.startsWith "http://" || u.startsWith "https://") = false) :
    routeURL cfg url label launch =
      pure (commandError cfg "" ("Invalid URL: " ++ encodeURL url)) := by
  simp [routeURL,enabled,invalid]

theorem browser_argument {prog parsed : String} (enabled : browserProgram cfg = some prog)
    (valid : Config.url? (encodeURL url) = some parsed)
    (protocol : parsed.startsWith "http://" = true ∨ parsed.startsWith "https://" = true) :
    routeURL cfg url label launch = launch prog (encodeURL url) := by
  have ok : (parsed.startsWith "http://" || parsed.startsWith "https://") = true :=
    Bool.or_eq_true_iff.mpr protocol
  simp only [routeURL,enabled,valid,Option.any,ok]
  rfl

end Vnpm.Runtime
