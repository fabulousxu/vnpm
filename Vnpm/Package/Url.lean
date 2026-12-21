import Vnpm.Package.Repository
import Vnpm.Package.Normalize
import Vnpm.Data.Inspect

namespace Vnpm.Package.Url

open Update Repository

inductive Page where
  | bugs | docs | repo
  deriving Repr, DecidableEq

def Page.name : Page → String
  | .bugs => "bugs"
  | .docs => "docs"
  | .repo => "repo"

def name (pkg : Json) := ((pkg.get? "name").map Inspect.asString).getD "undefined"

def title (page : Page) (pkg : Json) :=
  name pkg ++ " " ++ page.name ++ " available at the following URL"

def repository (pkg : Json) : Option String := do
  let repo := pkg.get "repository"
  let raw ← repo.string? <|> (repo.get "url").string?
  guard (!raw.isEmpty)
  return raw

def hosted (raw : String) := Hosted.parse? (raw.dropPrefix "git+").toString

def issues (bugs : Json) : Option String := do
  guard (truthy bugs)
  if let .str s := bugs then return s
  if truthy (bugs.get "url") then return Inspect.asString (bugs.get "url")
  if truthy (bugs.get "email") then return "mailto:" ++ Inspect.asString (bugs.get "email")
  none

def website (pkg : Json) := "https://www.npmjs.com/package/" ++ name pkg

structure Error where
  pkgid : String
  message : String
  deriving Repr, BEq

def browseRepo (id : String) (pkg : Json) : Except Error String := do
  let some raw := repository pkg | throw ⟨id,"no repository"⟩
  if let some r := hosted raw then
    match ((pkg.get "repository").get "directory").string? with
    | some path => return directory r path
    | none => return browse r
  let some url := unknown raw | throw ⟨id,"no repository: could not get url"⟩
  return url

def resolve (page : Page) (id : String) (pkg : Json) : Except Error String :=
  match page with
  | .bugs => .ok ((issues (pkg.get "bugs") <|> ((repository pkg).bind hosted).bind bugsUrl).getD (website pkg))
  | .docs =>
    let value := pkg.get "homepage"
    if truthy value then .ok (Inspect.asString value)
    else .ok ((((repository pkg).bind hosted).map docsUrl).getD (website pkg))
  | .repo => browseRepo id pkg

/-- Supplying a package bypasses selection entirely, including invalid
    workspace filters. No selection means pacote's local-prefix default. -/
def requests {m : Type → Type} [Monad m] (args : List String) (workspaces : Bool)
    (select : Unit → m (List String)) : m (List String) :=
  if !args.isEmpty then pure args
  else if workspaces then select () else pure ["."]

end Vnpm.Package.Url
