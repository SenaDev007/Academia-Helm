# -*- coding: utf-8 -*-
"""
Nettoyage batch 213 — supprime le tenant/draft/payments de test E2E et
restaure l'état du promoteur de recette (user.tenantId original, UserTenant
de test, souscriptions, école, niveaux, année académique, tracks, etc.).

Usage : python3 scripts/e2e_213_cleanup.py <tenantId> <draftId>
"""
import sys
sys.path.insert(0, '/home/z/my-project/scripts')
from _dsn_env import DB_URL
import psycopg2

PROMOTER_EMAIL = 'recette.promoteur@academia-helm.test'
ORIG_TENANT = '178d5b6b-d4f3-4246-bc8c-76a2e8fc2e4b'  # Academia Helm

def main():
    tenant_id = sys.argv[1]
    draft_id = sys.argv[2]
    conn = psycopg2.connect(DB_URL)
    cur = conn.cursor()

    def run(sql, params=(), label=''):
        cur.execute(sql, params)
        n = cur.rowcount
        print(f"  {label or sql[:60]}: {n}")
        return n

    print(f"Nettoyage tenant {tenant_id} / draft {draft_id}")

    # 1. Restaurer le promoteur
    run('UPDATE users SET "tenantId" = %s WHERE email = %s AND "tenantId" = %s',
        (ORIG_TENANT, PROMOTER_EMAIL, tenant_id), 'user.tenantId restauré')
    run('DELETE FROM user_tenants WHERE "tenantId" = %s', (tenant_id,), 'user_tenants')
    run('DELETE FROM user_roles WHERE "tenantId" = %s', (tenant_id,), 'user_roles')

    # 2. Dépendances du tenant (ordre : enfants d'abord)
    for table in [
        'student_enrollments', 'student_guardians', 'student_documents',
        'guardians', 'students', 'schools', 'school_levels', 'academic_years',
        'academic_tracks', 'academic_classes', 'subjects', 'subject_assignments',
        'billing_events', 'billing_documents', 'grading_policies', 'salary_policies',
        'school_settings', 'student_number_sequences',
    ]:
        try:
            run(f'DELETE FROM {table} WHERE "tenantId" = %s', (tenant_id,), table)
        except Exception as e:
            conn.rollback()
            print(f"  {table}: absente/ignorée ({str(e)[:60]})")

    # 3. Souscriptions (subscription par tenantId, helm_subscriptions par tenantId)
    try:
        run('DELETE FROM subscriptions WHERE "tenantId" = %s', (tenant_id,), 'subscriptions')
    except Exception as e:
        conn.rollback()
        print(f"  subscriptions: ignorée ({str(e)[:60]})")
    try:
        run('DELETE FROM helm_subscriptions WHERE "tenantId" = %s', (tenant_id,), 'helm_subscriptions')
    except Exception as e:
        conn.rollback()
        print(f"  helm_subscriptions: ignorée ({str(e)[:60]})")
    try:
        run('DELETE FROM settings_bilingual WHERE "tenantId" = %s', (tenant_id,), 'settings_bilingual')
    except Exception as e:
        conn.rollback()
        print(f"  settings_bilingual: ignorée ({str(e)[:60]})")

    # 4. Draft + paiements
    run('DELETE FROM onboarding_payments WHERE draft_id = %s', (draft_id,), 'onboarding_payments')
    run('DELETE FROM onboarding_drafts WHERE id = %s', (draft_id,), 'onboarding_drafts')

    # 5. Le tenant lui-même
    run('DELETE FROM tenants WHERE id = %s', (tenant_id,), 'tenants')

    conn.commit()

    # Vérification
    cur.execute('SELECT COUNT(*) FROM tenants WHERE id = %s', (tenant_id,))
    print(f"\nVérif tenant supprimé : {cur.fetchone()[0] == 0}")
    cur.execute('SELECT "tenantId" FROM users WHERE email = %s', (PROMOTER_EMAIL,))
    print(f"Vérif promoteur restauré sur {ORIG_TENANT[:8]} : {cur.fetchone()[0] == ORIG_TENANT}")
    conn.close()
    print("NETTOYAGE TERMINÉ")

if __name__ == '__main__':
    main()
