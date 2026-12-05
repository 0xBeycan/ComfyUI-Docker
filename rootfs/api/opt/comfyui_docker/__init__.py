"""The image's own pack, no nodes. /opt/ComfyUI/custom_nodes/comfyui_docker is a link to it, so
ComfyUI-Manager treats it as a local pack it can neither reinstall nor delete.
  - prestartup_script.py: COMFYUI_EXTRAS_ALLOW.
  - web/links.js: the file manager and terminal buttons in the frontend's action bar (UI image).
  - web/terminal.js: the Terminal tab in the frontend's bottom panel (UI image; xterm.js in web/vendor/).
"""

NODE_CLASS_MAPPINGS = {}
WEB_DIRECTORY = "web"
