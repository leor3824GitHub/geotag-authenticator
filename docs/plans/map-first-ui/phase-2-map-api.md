# Phase 2: Map and filter API

[Back to the plan](README.md)

**Goal:** the backend serves a map of all projects at any zoom level, with filters. Today the map draws only the first 50 search results.

## Endpoints

### `GET /v1/project-map`
Inputs: `west`, `south`, `east`, `north`, `zoom`, plus the shared filters.

Returns:
- `clusters`: position, count and the area to zoom to
- `pins`: project code, name, position and whether it has signed photos
- `total`: matching projects with a pin in the area
- `unlocated`: matching projects without a pin, anywhere

Behavior:
- Group on a fixed grid whose cell size depends on the zoom, not on the requested area. Clusters then stay put while the map moves.
- Widen the area to whole cells, so that clusters at the edge have full counts.
- At the closest zoom, return pins instead of clusters. Projects at the same point come back as one group with a list, since zooming cannot separate them.
- Cap the number of pins per response. Above the cap, return clusters.

It is not `/v1/projects/map`, because that would collide with `/v1/projects/{contract_id}`.

### `GET /v1/project-filters`
Returns the available values with project counts, including "Not stated". It applies the current filters, so cities are listed only after a province is chosen; there are about 1,260 in total.

### `GET /v1/projects`
Gains the same filters and an `offset` for paging. Sort order must be stable between pages.

## Shared filters
`q`, `region`, `province`, `city`, `infra_type`, `contract_status`, `has_photos`, `located`

- Build the filter once in `store.py` and use it in all three queries, so that the counts agree.
- Always pass values as parameters.
- Name it `contract_status`, never `status`, which means photo evidence elsewhere in this project.
- No contractor filter, and `q` does not match contractors.

## Database
- Add a spatial index that the area query uses, and confirm it with `EXPLAIN`.
- Text search can scan about 9,000 rows. Measure before adding a text index.

## Privacy
- An area centered on a person reveals where they are, and the server's access log records query strings. Clients therefore round the area outward to 0.01° (about 1 km) before sending it. The server rounds too, but that does not keep exact values out of the log.
- Do not log the areas anywhere else.

## Tests
- Cluster counts plus pins equal `total`, for several zoom levels and areas.
- Moving the area does not change a cluster's count or position.
- A project exactly on a cell or area edge is counted once.
- Several projects at one point; projects without a pin.
- Each filter alone and combined; "Not stated"; a project with two cities appears under both and is counted once in the total.
- Both sides of each limit: zoom, coordinates, pin cap and page size. Reversed areas are refused.
- `test_rules.py` covers the new endpoints: no device data, and no contractor in list or map responses.

## Done when
- With the DIME seed, the whole country loads as clusters and every located project can be reached by zooming in.
- Response times are measured on the full local seed and recorded in the change description.
