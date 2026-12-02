"""python-social-auth pipeline step for NetBox: Entra app role `netbox.admin` -> NetBox superuser.

Runs at every Entra login (SOCIAL_AUTH_PIPELINE in apps/netbox/values.yaml). The role comes from the Entra app
"NetBox (k3s)" (assigned to the group k3s-admins). Both directions: losing the role also removes superuser at the next
login, so manage admins in Entra, not in the NetBox UI. The local break-glass `admin` is not an SSO user and unaffected.
"""
import jwt

ADMIN_ROLE = "netbox.admin"


def roles_from(response):
    # The backend already validated this id_token (signature, audience, issuer) earlier in the same login.
    token = (response or {}).get("id_token")
    if not token:
        return []
    return jwt.decode(token, options={"verify_signature": False}).get("roles") or []


def entra_roles(backend, user=None, response=None, *args, **kwargs):
    if user is None:
        return
    admin = ADMIN_ROLE in roles_from(response)
    if user.is_superuser != admin:
        user.is_superuser = admin
        user.save(update_fields=["is_superuser"])


if __name__ == "__main__":  # self-test, run during the image build
    class U:
        is_superuser = False
        saved = 0
        def save(self, update_fields):
            self.saved += 1
    tok = lambda roles: jwt.encode({"roles": roles} if roles is not None else {}, "x" * 32, algorithm="HS256")
    u = U(); entra_roles(None, u, {"id_token": tok(["netbox.admin"])}); assert u.is_superuser and u.saved == 1
    entra_roles(None, u, {"id_token": tok(["netbox.admin"])}); assert u.saved == 1  # unchanged -> no write
    entra_roles(None, u, {"id_token": tok(None)}); assert not u.is_superuser  # role gone -> superuser removed
    entra_roles(None, None, {}); entra_roles(None, U(), None)  # no user / no token: no-op
    print("netbox_entra_roles selftest: OK")
