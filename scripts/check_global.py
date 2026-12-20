"""Global request fixtures from Arborist build-ideal-tree's global update group."""

from itertools import product

from check_ideal import example


def global_requests():
    from check_ideal_disk import catalog
    docs = {**catalog(), "@scope/a": {"1.0.0": {}, "2.0.0": {"dependencies": {"b": "^2"}}},
            "peer": {"1.0.0": {"peerDependencies": {"b": "2"}}}}
    requests = [
        {"update": True}, {"update": ["a"]}, {"update": ["b"]}, {"update": ["missing"]},
        {"update": ["@scope/a"]}, {"update": ["a", "b"]}, {"rm": ["a"]}, {"rm": ["missing"]},
        {"add": ["peer"]}, {"add": ["a@^1"]}, {"add": ["a@1", "b"]}, {"add": ["@scope/a"]},
        {"add": ["missing"]}, {"add": ["c"]}, {"update": ["a@1"]}, {"rm": ["a@1"]},
    ]
    for changes, layout in product(requests, range(5)):
        nodes = {}
        if layout:
            nodes["node_modules/.retired"] = {"name": "retired", "version": "1.0.0"}
            nodes["node_modules/@scope/.old"] = {"name": "@scope/old", "version": "1.0.0"}
            nodes["node_modules/a"] = {"name": "a", "version": "1.0.0", **docs["a"]["1.0.0"]}
            if layout == 2:
                nodes["node_modules/a/node_modules/b"] = {"name": "b", "version": "1.0.0"}
            if layout >= 3:
                nodes["node_modules/b"] = {"name": "b", "version": "1.0.0"}
                nodes["node_modules/@scope/a"] = {"name": "@scope/a", "version": "1.0.0"}
        links = {}
        if layout == 4:
            nodes["local"] = {"name": "local", "version": "2.3.4"}
            links = {"node_modules/local": "../local"}
        yield example({"missing": "1"}, docs, nodes=nodes, diskLinks=links, options={"global": True},
                      lock={"lockfileVersion": 99}, requests=changes, title=f"{changes} layout={layout}")
    for change in [{"update": True}, {"update": ["local"]}, {"update": ["a"]}, {"add": ["./local"]}]:
        yield example({}, docs, nodes={"local": {"name": "local", "version": "2.3.4"}},
                      diskLinks={"node_modules/local": "../local"}, options={"global": True},
                      requests=change, title=str(change))
