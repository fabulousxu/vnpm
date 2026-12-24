import Vnpm.Data.Brace

namespace Vnpm.Registry.NameBrace

/-- Retain the registry interface while sharing the bounded range parser
    with the directory and Git package walkers. -/
abbrev expand := Vnpm.Brace.expand

export Vnpm.Brace (maxTerms maxText sequence Frame Group group)

end Vnpm.Registry.NameBrace
