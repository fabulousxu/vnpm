import Vnpm.Package.Spec

namespace Vnpm.Package.Init.Create

structure Plan where
  packageName : String
  args : List String
  initPrivate : Option Bool
  deriving Repr, BEq

def Plan.argv (plan : Plan) := plan.packageName :: plan.args

def scopeOnly (text : String) : String :=
  let parts := text.splitOn "@"
  let version := parts[2]?.getD ""
  "@" ++ parts[1]?.getD "" ++ "/create" ++ (if version.isEmpty then "" else "@" ++ version)

def registryName (name spec : String) : String :=
  match Name.scope? name with
  | none => "create-" ++ name ++ "@" ++ spec
  | some scope =>
    scope ++ "/create-" ++ (name.drop (scope.length + 1)).toString ++ "@" ++ spec

private def replaceFirst (input key replacement : String) : String :=
  match input.splitOn key with
  | first :: next :: rest => first ++ replacement ++ String.intercalate key (next :: rest)
  | _ => input

def hostedName (input : String) (repo : Hosted.Repo) : String :=
  let parts := repo.project.splitOn "/"
  let project := parts.getLast?.getD ""
  let owner := if repo.provider == "gist" then
      let head := (input.splitOn "#").headD ""
      let left := ((head.splitOn "/").dropLast.getLast?).getD ""
      (left.dropPrefix "gist:").toString
    else String.intercalate "/" parts.dropLast
  if owner.isEmpty || owner == repo.host then input
  else replaceFirst input (owner ++ "/" ++ project) (owner ++ "/create-" ++ project)

def unsupported (text : String) : Spec.Error :=
  ⟨"EUNSUPPORTED", "Unrecognized initializer: " ++ text ++
    "\nFor more package binary executing power check out `npx`:" ++
    "\nhttps://docs.npmjs.com/cli/commands/npx"⟩

def translate (ctx : Spec.Context) (input : String) : Except Spec.Error String := do
  if input.startsWith "@" && input.length > 1 && !input.contains '/' then return scopeOnly input
  let r ← Spec.parse ctx input
  if let .git git := r.source then
    if let some repo := git.hosted then return hostedName input repo
  if !r.registry then throw (unsupported input)
  let some name := r.request.name |
    throw ⟨"", "Cannot read properties of undefined (reading 'replace')"⟩
  return registryName name r.request.rawSpec

def plan (ctx : Spec.Context) (input : String) (rest : List String) (privacy : Option Bool) :
    Except Spec.Error Plan :=
  (translate ctx input).map (fun name => ⟨name, rest, privacy⟩)

end Vnpm.Package.Init.Create
