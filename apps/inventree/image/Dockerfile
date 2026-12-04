# InvenTree with plugins (built by .github/workflows/images.yml, pinned by digest in apps/inventree/values.yaml).
# Baked in instead of plugins.txt + "check plugins on startup": no PyPI download at every start, and the init
# container (invoke migrate) sees the plugins too. Tag: <inventree version>-<image revision>; bump both together.
# inventree-kicad-plugin 2.x needs InvenTree >= 1.2 (its README), inventree-mcp needs >= 1.5 (MIN_VERSION).
FROM docker.io/inventree/inventree:1.7.5@sha256:c5d91525cec6c91d11057068993601fb8769ca7bdebe999f06ba7e93af4bec5a
RUN pip install --no-cache-dir --disable-pip-version-check inventree-mcp==0.4.2 inventree-kicad-plugin==2.5.0
