import Vnpm.Api.ConfigAgent

namespace Vnpm.Config.Agent

theorem matched (name value rest : String)
    (hit : (rest.take (name ++ "}").length).toString.toLower = name ++ "}") :
    piece name value rest = value ++ (rest.drop (name ++ "}").length).toString := by
  simp only [piece,hit,beq_self_eq_true,↓reduceIte]

theorem unknown (name value rest : String)
    (miss : (rest.take (name ++ "}").length).toString.toLower ≠ name ++ "}") :
    piece name value rest = "{" ++ rest := by
  simp only [piece,beq_iff_eq,miss,↓reduceIte]

theorem empty_variables (s : String) : render s [] = JS.trim s := by rfl

theorem first_variable (s k v : String) (rest : List (String × String)) :
    render s ((k,v) :: rest) = render (replace s k v) rest := by rfl

end Vnpm.Config.Agent

namespace Vnpm.Api.ConfigAgent

open Config

theorem no_vendor (repo : Bool) (host runner : String) :
    vendor "" repo host runner = "" := by
  have e : slug "" = "" := by decide
  simp [vendor,e]

theorem non_github (name host runner : String) (known : (slug name) ≠ "") :
    vendor name false host runner = "ci/" ++ slug name := by
  simp [vendor,known]

theorem github_runner (runner : String) (managed : JS.trim runner = "github-hosted") :
    vendor "github actions" true "github.com" runner = "ci/github-actions/dotcom-hosted" := by
  have name : slug "github actions" = "github-actions" := by decide
  simp only [vendor,managed,name]
  decide

theorem plain_iff (vars : List (String × String)) :
    plain vars = true ↔ ∀ v ∈ vars, v.2.contains '$' = false := by
  simp [plain]

theorem native_replacement (template version node os arch ci : String) (ws : Bool)
    (hasDollar : version.contains '$' = true) :
    response (.str template) (.str version) node os arch ci ws = .arr [.str ci,.bool ws] := by
  simp at hasDollar
  simp [response,Json.string?,plain,Agent.variables,hasDollar]

theorem literal_replacement (template version node os arch ci : String) (ws : Bool)
    (literal : ∀ v ∈ Agent.variables node version os arch ws ci, v.2.contains '$' = false) :
    response (.str template) (.str version) node os arch ci ws =
      .str (Agent.render template (Agent.variables node version os arch ws ci)) := by
  simp [response,Json.string?,(plain_iff _).mpr literal]

end Vnpm.Api.ConfigAgent
