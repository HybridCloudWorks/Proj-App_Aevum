# Dependency management

Aevum uses one reviewed dependency graph per ecosystem.

## Apple app

`ios/project.yml` sets one exact Firebase version. Dependabot cannot read an XcodeGen project, so change it by hand in a pull request.

## Cloud Functions

Every direct Python requirement uses an exact `==` pin. CI rejects unpinned direct requirements before installing and testing the preservation processor.

## Terraform

Each root module commits its own `.terraform.lock.hcl`. CI requires both files, initializes with `-lockfile=readonly`, validates both roots, and fails if initialization changes either lock.

## Automated updates

Dependabot checks both Python functions, both Terraform roots, and GitHub Actions weekly. Minor and patch updates are grouped where supported; changes remain pull requests subject to the normal validation and review gates. Major updates remain isolated for explicit compatibility review.
