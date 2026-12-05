"""COMFYUI_EXTRAS_ALLOW: load only the listed built-in extra node files (comfy_extras/*.py).

Empty or unset (the default) changes nothing. Set it, space or comma separated, to the files an app's
workflows use (`comfyui-extras-for` prints the list from the workflows), and the other built-in extra
files are not imported at startup. A workflow that needs a skipped file fails at /prompt with
missing_node_type, not at startup.

ComfyUI has no flag for this: nodes.init_builtin_extra_nodes walks a fixed list and calls
nodes.load_custom_node, which it looks up as a module global. This prestartup script runs before
`nodes` is imported, so it hooks that import and wraps both functions; ComfyUI's files are untouched.
"""

import importlib.abc
import importlib.machinery
import logging
import os
import sys

log = logging.getLogger("comfyui_docker")

ALLOW = {name if name.endswith(".py") else name + ".py"
         for name in os.environ.get("COMFYUI_EXTRAS_ALLOW", "").replace(",", " ").split()}


def wrap(nodes):
    load_custom_node = nodes.load_custom_node
    init_builtin_extra_nodes = nodes.init_builtin_extra_nodes
    seen, skipped = set(), []

    async def load_only_allowed(module_path, ignore=None, module_parent="custom_nodes"):
        if module_parent == "comfy_extras":
            name = os.path.basename(module_path)
            seen.add(name)
            if name not in ALLOW:
                skipped.append(name)
                return True  # skipped on purpose, not an import failure
        return await load_custom_node(module_path, set() if ignore is None else ignore, module_parent)

    async def init_and_report():
        failed = await init_builtin_extra_nodes()
        log.info("[comfyui_docker] COMFYUI_EXTRAS_ALLOW: loaded %d built-in extra files, skipped %d",
                     len(seen) - len(skipped), len(skipped))
        unknown = sorted(ALLOW - seen)
        if unknown:
            log.warning("[comfyui_docker] COMFYUI_EXTRAS_ALLOW names no such file: %s", " ".join(unknown))
        return failed

    nodes.load_custom_node = load_only_allowed
    nodes.init_builtin_extra_nodes = init_and_report


class NodesImportHook(importlib.abc.MetaPathFinder):
    """Wraps ComfyUI's top-level `nodes` module right after it is executed."""

    def find_spec(self, fullname, path=None, target=None):
        if fullname != "nodes":
            return None
        sys.meta_path.remove(self)
        spec = importlib.machinery.PathFinder.find_spec(fullname, path)
        if spec is None or spec.loader is None:
            return spec
        exec_module = spec.loader.exec_module

        def exec_and_wrap(module):
            exec_module(module)
            wrap(module)

        spec.loader.exec_module = exec_and_wrap
        return spec


if ALLOW:
    sys.meta_path.insert(0, NodesImportHook())
