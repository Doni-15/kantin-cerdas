"""Create 30 login-capable demo accounts via Supabase Auth Admin API.
Run only against the staging project. No admin credentials are changed.
Requires the official supabase Python package. Never commit keys/passwords.
"""
from getpass import getpass
from urllib.parse import urlparse

from supabase import create_client

DATASET = "kc-demo-v2-20261205"
GROUPS = {
    "customer": ["Andi Pratama", "Siti Aulia", "Rizky Ramadhan", "Nadia Putri", "Bima Saputra",
                 "Dewi Lestari", "Fajar Hidayat", "Nabila Sari", "Arif Maulana", "Intan Permata"],
    "pending": ["Rina Maharani", "Dimas Kurniawan", "Maya Safitri", "Ilham Akbar", "Ayu Wulandari"],
    "rejected": ["Bayu Firmansyah", "Tari Melati", "Rafi Nugraha", "Wina Amelia", "Reza Aditya"],
    "owner": ["Hendra Wijaya", "Ratna Siregar", "Agus Santoso", "Mira Nasution", "Yusuf Harahap",
              "Lina Hartati", "Dedi Ginting", "Nur Hasanah", "Rudi Sembiring", "Sri Handayani"],
}


def main() -> None:
    url = input("Staging SUPABASE_URL: ").strip().rstrip("/")
    parsed = urlparse(url)
    if parsed.scheme != "https" or not parsed.hostname or not parsed.hostname.endswith(".supabase.co") or parsed.path or parsed.query or parsed.fragment or parsed.username or parsed.password or parsed.port:
        raise SystemExit("Expected the HTTPS URL of your Supabase staging project.")
    if input(f"Confirm {parsed.hostname} is isolated staging (type STAGING): ") != "STAGING":
        raise SystemExit("Cancelled; no changes made.")
    key = getpass("Staging Supabase secret/service_role key (hidden): ").strip()
    password = getpass("Shared demo password (enter the agreed password): ")
    if len(password) < 12 or password != getpass("Repeat demo password: "):
        raise SystemExit("Passwords do not match or are too short.")
    if not key:
        raise SystemExit("Missing staging admin key.")

    client = create_client(url, key)
    expected = {
        f"kc.demo.{group}{i:02d}@example.com": (group, name)
        for group, names in GROUPS.items()
        for i, name in enumerate(names, 1)
    }
    existing = {}
    page = 1
    while True:
        users = client.auth.admin.list_users(page=page, per_page=100)
        for user in users:
            if user.email and user.email.lower() in expected:
                existing[user.email.lower()] = user
        if len(users) < 100:
            break
        page += 1
    # Fail before creating accounts if an email belongs to an unrelated account.
    for email, user in existing.items():
        metadata = user.app_metadata or {}
        group, _ = expected[email]
        allowed_roles = {"customer", "owner"} if group == "owner" else {"customer"}
        if (metadata.get("kc_demo_dataset") != DATASET or metadata.get("kc_demo_group") != group
                or metadata.get("kantin_role") not in allowed_roles or not user.email_confirmed_at):
            raise SystemExit(f"Existing account conflict: {email}. Nothing was overwritten.")

    for email, (group, name) in expected.items():
        if email in existing:
            print(f"SKIP existing demo account: {email}")
            continue
        try:
            result = client.auth.admin.create_user({
                "email": email,
                "password": password,
                "email_confirm": True,
                "app_metadata": {"kantin_role": "customer", "kc_demo_dataset": DATASET, "kc_demo_group": group},
                "user_metadata": {"display_name": name, "registration_name": name},
            })
            if not result.user:
                raise RuntimeError("No user returned")
        except Exception as exc:
            print(f"Stopped creating {email}: {type(exc).__name__}. Previously created accounts remain; rerun with the same password.")
            raise SystemExit(1) from None
        print(f"CREATED: {email}")
    print("30 demo account identities are present. Owners remain customers until SQL stage 03 approves their applications.")
    print("Existing demo passwords are never reset on rerun. Verify login before continuing.")


if __name__ == "__main__":
    main()
