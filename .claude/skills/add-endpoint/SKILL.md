---
name: add-endpoint
description: Add or change an API endpoint in the FastAPI backend, with its query, errors and tests. Use for any new route under /v1.
argument-hint: "[METHOD] [path]"
---

# Add Endpoint

1. **Check the scope.** Compare it with the blueprint and the hard rules in `CLAUDE.md`. Stop and ask if it would write to an outside source, expose device data or publish a new kind of claim about a project.
2. **Add the query** to `backend/store.py` as a function that takes `conn` first and uses query parameters.
3. **Add the route** inside `create_app` in `backend/main.py`:

   ```python
   @app.get("/v1/things/{thing_id}")
   def get_thing(thing_id: str):
       with pool.connection() as conn:
           thing = store.get_thing(conn, thing_id)
       if not thing:
           raise api_error(404, "thing_not_found", "No thing has this ID.")
       return thing
   ```

   Validate request bodies with a Pydantic model, reusing `Sha256Hex` and `ContractId` from `manifest.py`.
4. **Test it** in `backend/tests/`: success, each error code, and that the response holds no `device_id_hash`.
5. **Update** the API table in `CLAUDE.md`, then use the `run-checks` skill.
