# NetBox with plugins (built by .github/workflows/images.yml, pinned by digest in apps/netbox/values.yaml).
# Plugin versions follow the NetBox minor: netbox-floorplan-plugin 0.10.x = NetBox 4.7.x (its COMPATIBILITY.md).
# Bump both together; the tag is <netbox version>-<image revision>. netbox_entra_roles.py: Entra role -> superuser. At runtime the chart writes PLUGINS from values.yaml.
FROM ghcr.io/netbox-community/netbox:v4.7.6@sha256:b8df1ddcef0e7a1844b975f20daa0d50fc72820cddb06cb71f21b86bd83a9eb0
# plugins.py only for this build step: collectstatic copies a plugin's static files only when the plugin is enabled
RUN /usr/local/bin/uv pip install --python /opt/netbox/venv/bin/python --no-cache netbox-floorplan-plugin==0.10.0 \
 && printf 'PLUGINS = ["netbox_floorplan"]\n' > /tmp/plugins.py \
 && cp /etc/netbox/config/plugins.py /tmp/plugins.py.orig \
 && cp /tmp/plugins.py /etc/netbox/config/plugins.py \
 && SECRET_KEY="build-only-not-a-secret-0123456789-0123456789-0123456789" /opt/netbox/venv/bin/python /opt/netbox/netbox/manage.py collectstatic --no-input \
 && cp /tmp/plugins.py.orig /etc/netbox/config/plugins.py && rm -f /tmp/plugins.py /tmp/plugins.py.orig
COPY netbox_entra_roles.py /opt/netbox/netbox/netbox_entra_roles.py
RUN /opt/netbox/venv/bin/python /opt/netbox/netbox/netbox_entra_roles.py
