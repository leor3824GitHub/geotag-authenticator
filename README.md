# GeoTag Authenticator

An open-source, read-only tool for checking photos of Philippine public infrastructure projects. It uses signed captures and perceptual hashing rather than easily forged EXIF metadata.

> **Disclaimer:** This software is an independent civic-tech verification utility. It is **not** an official portal or audit determination of COA, DBM, DPWH, or any Philippine government agency. Status labels indicate technical evidence checks, not legal findings of fraud.

## Quick start

Requires Docker.

```bash
docker compose up --build api            # http://localhost:8000 (API docs at /docs)
docker compose run --build --rm test     # run the tests
```

The bundled projects are synthetic. Local development runs with `ATTESTATION_MODE=dev`, so captures are labeled `MOCK_DEV` or `UNAVAILABLE` and never count toward a project's public status.

The backend and web verifier work. The Android [capture app](mobile/README.md) is built but not yet field-tested, and device attestation is not built. See the [project blueprint](geotag_authenticator_project_blueprint.md) for the design.

## Screenshots

The web verifier with the synthetic seed projects (no real project data):

| Find a project | Project page |
| --- | --- |
| ![Project search on a map of the Philippines](docs/screenshots/web-projects.png) | ![A synthetic project with its pin and project area](docs/screenshots/web-project.png) |

## License

Source code: [Apache-2.0](LICENSE). External project data stays under its publishers' terms. Map data © OpenStreetMap contributors.
