-- One person = one family (since 0007), so the "families per person" setting is gone.
DELETE FROM app_config WHERE key = 'max_families_per_user';
