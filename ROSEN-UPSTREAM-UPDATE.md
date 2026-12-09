# Playbook: update the fork to a new upstream release

For maintainers and for coding agents. Triggered by an issue titled "New upstream release X (fork is based on Y)"
(label `upstream-update`, opened weekly by `rosen-upstream-check`). Background and policies: `ROSEN-FORK.md`.

Current base: upstream release `1.0.12` = upstream tag `20261117.1` (commit `3ea8b2f`). Update this line in the PR.

## Rules

- Base the fork only on upstream **releases** (GitHub Releases of `Azure/azure-devops-cli-extension`), never on unreleased `master`.
- `rosen/main` is protected: no force pushes, changes only through a pull request. Therefore **merge** the new upstream tag
  into a work branch; do not rebase `rosen/main`.
- Never delete or recreate a release or tag. If a release is wrong, publish `.postN+1`.
- The patch must stay small: allowlist logic in `uri.py` and `services.py`, plus its tests. Do not add unrelated changes.
- Never commit secrets, never push to `rosen/main` or tags directly (only admins may bypass, and only deliberately).

## Steps

1. **Find the new release and tag**
   ```powershell
   gh release list -R Azure/azure-devops-cli-extension --exclude-drafts --exclude-pre-releases --limit 3
   git remote add upstream https://github.com/Azure/azure-devops-cli-extension.git   # skip if present
   git fetch --tags upstream
   ```
   The release name contains the version (`... Azure CLI 1.0.11`), the tag is a date such as `20261015.1`.

2. **Review the upstream diff for security fixes and API changes** (old tag = current base tag above)
   ```powershell
   git diff <old-tag>..<new-tag> --stat -- azure-devops
   git diff <old-tag>..<new-tag> -- azure-devops/azext_devops/dev/common
   ```
   Pay attention to `uri.py`, `services.py`, `credential*`/token handling and anything that touches host validation or
   authentication. Summarize notable or security-relevant changes in the PR description.

3. **Create a work branch and merge the tag**
   ```powershell
   git switch rosen/main; git pull
   git switch -c rosen/update-<upstream-version>
   git merge <new-tag>
   ```
   Conflicts are expected only in `uri.py`, `services.py` and `version.py`. Keep the upstream changes and re-apply the
   allowlist patch on top. Check with `git diff <new-tag> -- azure-devops` that the only differences to upstream are the
   allowlist patch, its tests and `version.py`.

4. **Set the version** in `azure-devops/azext_devops/version.py` to `<upstream-version>.post1`
   (e.g. `VERSION = "1.0.11.post1"`). Update the "Current base" line above.

5. **Run the tests** from `azure-devops\`:
   ```powershell
   python -m unittest discover -s azext_devops\tests\latest\common -t . -p "test_onprem_hosts.py"
   ```
   Also run the upstream tests of the touched modules (`test_uri*`, `test_services*` if present). Credential tests that
   need `keyring` can fail locally if it is not installed; install it or ignore only those.

6. **Open a pull request** to `rosen/main`. CI (`test`) must be green and a maintainer other than the author must approve
   (code owner review). Merge with a merge commit.

7. **Test matrix** (an agent may run it, read-only; the maintainer decides whether the result is sufficient).
   Run it against the PR branch **before** merging, on on-prem (`tfs.roseninspection.net`) and cloud (`dev.azure.com`),
   in pwsh 7, Windows PowerShell 5.1 and WSL (where available). Record the result in the PR.

   **Agent procedure** (do not ask the maintainer for test targets; discover them with the CLI, ask only if discovery
   fails for a server)
   1. **Check the prerequisites first, and stop with a clear message if one is missing** (nothing may be changed yet):
      ```powershell
      az --version                                          # core version must satisfy azext_metadata.json
      az account show --query user.name -o tsv              # cloud: logged in to Azure CLI?
      az devops configure --list                            # default organization and project (cloud)
      Get-Content "$env:USERPROFILE\.azure\azuredevops\organization_list"   # servers with a stored PAT (names only)
      $env:AZURE_DEVOPS_EXT_ONPREM_HOSTS                    # allowlisted on-prem hosts
      & "<AZ-CLI-DIR>\python.exe" -c "import keyring"       # keyring present in Azure CLI's Python?
      python --version; git --version                       # needed for the wheel build
      ```
      - Cloud is usable if `az account show` succeeds or `organization_list` has a `dev.azure.com`/`visualstudio.com` entry.
      - On-prem is usable if a host from `AZURE_DEVOPS_EXT_ONPREM_HOSTS` has an entry in `organization_list` and `keyring`
        imports. If `keyring` is missing or the PAT is gone, ask the maintainer to run
        `az devops login --organization <COLLECTION-ROOT>` (interactive, the agent must not handle the PAT). A server whose
        prerequisites are missing is reported as "not tested", with the reason.
   2. **Build the wheel and install it.** Tell the maintainer that the regular installation is replaced and remember the
      previous version (`az extension list`).
      ```powershell
      git switch <pr-branch>
      cd azure-devops; python -m pip wheel . --no-deps -w ..\dist; cd ..
      az extension remove --name azure-devops
      az extension add --source (Get-ChildItem dist\azure_devops-*.whl).FullName --yes
      az extension show --name azure-devops --query version -o tsv    # expect <upstream-version>.post1
      ```
   3. **Discover read-only test targets per server** (use existing credentials only; never print, log or store tokens or
      PATs, and never use `--debug`, it logs token data):
      - Organization/collection URL: cloud from `az devops configure --list`; on-prem from the remotes of local clones
        (`git remote get-url origin` in the repositories below `D:\GIT` whose host is in the allowlist), the collection is
        the URL up to the project, e.g. `https://tfs.roseninspection.net/tfs/CBSWCollection`.
      - Project: `az devops project list --organization <ORG-URL> --query "value[].name" -o tsv`; prefer the project of a
        local clone, else the configured default.
      - Repository: `az repos list --project <PROJECT> --organization <ORG-URL> --query "[].name" -o tsv`; take the first
        one (or the repo of the local clone). Always take the repository from the same project as the project you test.
      - Work item: query the project with the **literal** project name; `@project` silently returns nothing
        (`az boards query --project <PROJECT> --organization <ORG-URL> --wiql "SELECT [System.Id] FROM WorkItems WHERE [System.TeamProject] = '<PROJECT>' AND [System.ChangedDate] >= @today - 90"`),
        trying other projects if it is empty. An empty result means "check the query", not "no work items": verify
        with a second query before reporting `boards work-item show` as "not tested".
      - Pipelines: only `az pipelines list` and `az pipelines runs list`, never start a run.
      - Local clone for the git check: a clone whose remote points to a cloud repository.
   4. Run the read-only checks per server and per shell with `.github/scripts/test-matrix.ps1`
      (`-Org <ORG-URL> -Project <PROJECT> -Repo <REPO> [-WorkItemId <ID>] [-Clone <LOCAL-CLONE>]`), or manually:
      ```powershell
      az devops project show --project <PROJECT> --organization <ORG-URL> --query name -o tsv
      az repos show --repository <REPO> --project <PROJECT> --organization <ORG-URL> --query defaultBranch -o tsv
      az repos pr list --status active --top 3 --project <PROJECT> --organization <ORG-URL>
      az boards work-item show --id <WORK-ITEM-ID> --organization <ORG-URL>
      az pipelines list --project <PROJECT> --organization <ORG-URL>
      az pipelines runs list --top 3 --project <PROJECT> --organization <ORG-URL>
      az devops invoke --area core --resource projects --organization <ORG-URL>
      ```
      Git integration (changed in the code path of `git.py`): inside a clone of a **cloud** repository run
      `az repos list --detect true --query "[0].name" -o tsv`. On-prem hosts are intentionally not auto-detected (the
      organization URL must be passed explicitly), so `no Azure DevOps remote was found` is the expected result there.
      Negative test (the allowlist must reject unknown hosts; use a non-resolvable host so no credential can leak):
      `az repos list --organization https://unknown-host.invalid --project x` must fail with an error.
      Note: in WSL the `az` found on PATH may be the Windows wrapper; only count WSL as tested with a Linux-native `az`.
   5. Restore the previous defaults (`az devops configure --defaults ...`) and the previous extension version.
   6. Post the result as a table (shell x server, passed, failed or not tested, with the reason) in the PR. Only
      report what was actually measured.

   Never run write operations (`az pipelines run`, creating or updating work items, pull requests or repos).

8. **Release** (maintainer, after the PR is merged and the matrix passed; an agent does this only when the maintainer
   explicitly instructs it to):
   ```powershell
   git switch rosen/main; git pull
   git tag v<upstream-version>.post1
   git push origin v<upstream-version>.post1
   ```
   `rosen-release` builds the wheel and creates the GitHub Release, then `rosen-index` republishes the index.
   Publishing on GitHub Pages takes about 1 to 6 minutes.

9. **Verify**: `az extension update --name azure-devops` (with the ROSEN index configured) installs the new version and
   `az extension show --name azure-devops --query version -o tsv` prints `<upstream-version>.post1`.
   Close the issue.

## What an agent may and may not do

- May: steps 1 to 7 (research, diff review, merge, conflict resolution, version bump, tests, pull request, read-only
  test matrix with the maintainer's existing credentials).
- Only on explicit instruction by the maintainer in the current session (never on its own initiative, not even when the
  playbook lists the step): merge the PR, push tags, create releases (step 8), close the issue.
- Must not, even when instructed: delete or recreate tags or releases, change rulesets, run write operations against
  the servers, expose credentials, or report test results it did not measure.
- Should state clearly in the PR which upstream changes were reviewed and what it could not verify.
