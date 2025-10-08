## Context
[ Write 1-3 sentences describing what you did and why here ]

- [ ] Internal only (check this box this PR should not appear in external facing docs/changelog)

## Testing

- [ ] `dbt build model_name+` screenshot (must include downstream models which can be done using `build_dev_schema_target` which updates prod tables; backfill must be done separately)
- [ ] Successful RETL screenshot
- [ ] Ran make generate schema for changed assets
- [ ] Screenshots of changed data **in local frontend** or **Snowflake if asset isn't in backend yet**


Tick the following only after PR has been approved and before it is merged: 
- [ ] Added clear and concise metric definitions + methodology to the admin dashboard
- [ ] If methodology was changed, describe the changes in the 'Changelog' in the admin dashboard

## Other
