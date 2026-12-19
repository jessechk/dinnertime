<img src="assets/icon.svg" width="64" height="64" alt="">

# Dinnertime

A private meal-planning app for our family, replacing Mealime. Pick dinners for the week, get a grocery list, and cook step by step.

**Status:** early proof of concept. The iOS app shows a list of sample recipes and a full recipe page with cook mode. No server yet.

## Layout

| Folder | What's in it |
|---|---|
| `apps/ios/` | Native iOS app (SwiftUI, iOS 26+) |
| `docs/` | [The plan](docs/PLAN.md) and the recipe catalogue format |
| `tools/rescue/` | Scripts that saved and checked the old Mealime recipes |
| `tools/poc/` | Builds the sample recipes bundled into the iOS app |

Planned: a web app and a Cloudflare backend (Workers, D1, R2). See [docs/PLAN.md](docs/PLAN.md).

## Running the iOS app

1. Build the sample data (needs the local, git-ignored `archive/` and `build/` folders):
   `python3 tools/poc/build_sample.py`
2. Open `apps/ios/Dinnertime.xcodeproj` in Xcode 26 and run on a simulator.

The rescued recipe data and photos are private and are never committed.
