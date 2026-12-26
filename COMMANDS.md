# MT DevOps Framework - Command Reference

This document is automatically generated on every sync and lists all available framework functions and aliases.

---

## 🔗 Aliases
Shortcuts for common commands and CLI replacements.
### Configuration Management
| Command | Description |
|---|---|
| `mt-reload-config` | Config: Forcefully re-parse config.yaml and reload environment variables |

### Development & Build Tools
| Command | Description |
|---|---|
| `boot-run` | Dev: Spring Boot - Run application |
| `mci` | Dev: Maven - Clean and Install |
| `pip-load` | Dev: Python - Install pip requirements |
| `pip-save` | Dev: Python - Save pip requirements |
| `ruff-fmt` | Dev: Python - Format Python files and imports using Ruff (recursive, rewrites files; see ruff-check) |
| `venv-make` | Dev: Python - Create & active Python venv |
| `venv-up` | Dev: Python - Activate existing Python venv |

### GCP: Configuration & Authentication
| Command | Description |
|---|---|
| `gcpp` | GCP: Legacy shortcut to set project |

### GCP: Resources & Services
| Command | Description |
|---|---|
| `bq-ls` | GCP: BigQuery - List datasets in project |
| `gce-ls` | GCP: Compute - List all VM instances |
| `gce-ssh` | GCP: Compute - SSH into an instance |
| `gcl-gar-ls` | GCP: Artifact Registry - List repositories |
| `gcl-iam-ls` | GCP: IAM - List service accounts in active project |
| `gcl-ps-subs` | GCP: PubSub - List subscriptions |
| `gcl-ps-topics` | GCP: PubSub - List topics |
| `gcs-ls` | GCP: Cloud Storage - List buckets or contents |

### Modern CLI Replacements
| Command | Description |
|---|---|
| `cat` | CLI: bat - Print file contents with syntax highlighting |
| `ccat` | CLI: bat - Print file contents with line numbers & Git gutters |
| `json-fmt` | CLI: jq - Pretty-print JSON stream |
| `ll` | CLI: eza - Detailed list with Git status |
| `ls` | CLI: eza - List files with directories first |
| `rg` | CLI: rg - Search with smart case, include hidden, ignore .git |
| `tree` | CLI: eza - Display directory structure as a tree |
| `tree-clean` | CLI: eza - Display directory structure ignoring bloat (.git, node_modules, etc) |
| `yaml-fmt` | CLI: yq - Pretty-print YAML stream |

### MyTools Documentation & Runner
| Command | Description |
|---|---|
| `mt-search` | MyTools: Search through available mytools commands (Alias) |

### Path & URL Launchers (Config-Driven)
| Command | Description |
|---|---|
| `cd-mt-git-local` | System: Change directory to dotfiles repository root (Alias) |

### Private Aliases (local-only -- never synced to the framework repo)
| Command | Description |
|---|---|
| `mt-history` | System: Display history of executed framework commands (Alias) |

### System & Navigation Aliases
| Command | Description |
|---|---|
| `cd-bashd` | System: Change directory to ~/.bash.d |
| `cd-git-home` | System: Change directory to ~/vcs |
| `cd-git-personal` | System: Change directory to ~/vcs/personal |
| `refresh` | System: Reload Bash profile and caches |
| `reload` | System: Reload Bash profile and caches |
| `sys-update-install` | System: Update, Upgrade, Boostrap, and Reload |

### Terraform & Kubernetes Wrappers
| Command | Description |
|---|---|
| `tf-scan` | Terraform: Scan local terraform directory (./terraform) with Checkov |

### Terraform Aliases
| Command | Description |
|---|---|
| `tf` | Terraform: Core Execution |
| `tf-refresh` | Terraform: Refresh state without applying changes (Modern) |
| `tfa` | Terraform: Apply changes |
| `tfap` | Terraform: Apply the saved plan file |
| `tfay` | Terraform: Apply changes (Auto-Approve) |
| `tfc` | Terraform: Open interactive console |
| `tfd` | Terraform: Destroy infrastructure |
| `tfdy` | Terraform: Destroy infrastructure (Auto-Approve) |
| `tff` | Terraform: Format all files recursively |
| `tfin` | Terraform: Initialize working directory |
| `tfinu` | Terraform: Initialize and upgrade modules/providers |
| `tfo` | Terraform: Read outputs from state |
| `tfp` | Terraform: Generate execution plan |
| `tfpd` | Terraform: Generate destruction plan |
| `tfpo` | Terraform: Generate a saved plan file (tfplan) |
| `tfs` | Terraform: State management commands |
| `tfsh` | Terraform: Show current state or plan |
| `tfsls` | Terraform: List resources in state |
| `tfsmv` | Terraform: Move an item in state |
| `tfsrm` | Terraform: Remove an item from state |
| `tfssw` | Terraform: Show a single resource in state |
| `tfv` | Terraform: Validate configuration files |
| `tfw` | Terraform: Workspace management commands |
| `tfwde` | Terraform: Delete a workspace |
| `tfwls` | Terraform: List workspaces |
| `tfwnw` | Terraform: Create a new workspace |
| `tfwst` | Terraform: Select an existing workspace |
| `tfwsw` | Terraform: Show the current workspace name |
| `tfy` | Terraform: Shortcut alias for tf-yaml |

### Version Control (Git) - Core Helpers
| Command | Description |
|---|---|
| `git-clean-local` | Git: Delete local and remote branches merged into default branch |

### Zoxide (Smart cd replacement)
| Command | Description |
|---|---|
| `mt-hard-reload` | System: Forcefully clear and rebuild all background caches and reload profile |
| `mtindp` | MT-Framework: Update the DevOps-MT-Framework with Shellcheck and Backup Creation |
| `mtupd` | Version Control (Git) - Profile Synchronisation: Auto-sync framework with Shellcheck, Backup, AI Commit-Grouping/README Summary, and Auto-Merge |
| `mtupd-fast` | Version Control (Git) - Fast Update: Update Framework with Shellcheck, Backup and Auto-Merge, skipping AI commit-grouping/README summarization |

---

## 🛠️ Functions
Complex bash functions, framework utilities, and automated workflows.
### AI Workflows & LLM API Integration
| Command | Description |
|---|---|
| `ai` | AI: Query configured LLM with prompt and optional context |
| `ai-explain` | AI: Explain a terminal command in detail, grounding the explanation in its |
| `ai-session` | AI: Read past Claude Code sessions: list or search them, or print one as a |
| `mt-ai-debug` | AI: Debug and explain the last failed terminal command |
| `mt-ai-models` | AI: Print the live model catalog for one or both cloud providers, |
| `mt-ai-quota` | AI: Check API quota and rate limits for the active AI provider |
| `mt-set-claude-model` | AI: Set which Claude model 'ai'/'ai-explain'/'tf-ai-iam' use when |
| `mt-set-gemini-model` | AI: Set which Gemini model 'ai'/'ai-explain'/'tf-ai-iam' use when |

### Base64 Encoding & Decoding Utilities
| Command | Description |
|---|---|
| `base64-cli` | System: Encode or decode a string, file, or stream to/from Base64 |
| `base64-dec` | System: Decode a Base64 string, file, or stream (shortcut for `base64-cli -d`) |
| `base64-enc` | System: Encode a string, file, or stream to Base64 (shortcut for `base64-cli`) |

### Configuration Management
| Command | Description |
|---|---|
| `mt-add-sync-url` | Config: Set the sync repository URL |
| `mt-become-collaborator` | Config: Interactive one-time setup wizard for collaborators who don't |
| `mt-get-gemini-status` | AI: Print current Gemini API model version and extended reasoning mode toggle |
| `mt-load-config` | Config: Forcefully re-parse config.yaml and reload environment variables |
| `mt-migrate-config` | Config: Detect and clean up legacy config.yaml keys left behind by past |
| `mt-open-config` | Config: Open bash.d directory and config.yaml in IDE |
| `mt-set-cicd` | Config: Set default CI/CD provider |
| `mt-set-default-ai` | Config: Set default AI model provider |
| `mt-set-default-ide` | Config: Set default terminal IDE launcher |
| `mt-set-radar-index-warning-threshold` | Config: Set how many repos mt-radar --index can be about to actually |
| `mt-set-theme` | Config: Set terminal color theme |
| `mt-setup` | Config: Launch the interactive Master Setup Wizard Menu |
| `mt-toggle-ai` | Config: Toggle global AI prompt and workflow integration (true/false) |
| `mt-toggle-display` | Config: Show/hide individual prompt segments (Git, GCP, AI provider, |
| `mt-toggle-format-on-push` | Config: Toggle global format-on-push behavior (true/false) |
| `mt-toggle-radar-index-warning` | Config: Toggle mt-radar --index's bulk-indexing quota warning (true/false) |
| `mt-toggle-update-confirm` | Config: Toggle whether mt-get-update pauses to confirm before overwriting |
| `mt-wizard-ai` | Config: Interactive AI Setup Menu |
| `mt-wizard-cicd` | Config: Interactive CI/CD Setup Menu |
| `mt-wizard-docker` | Config: Interactive Docker Configuration Wizard -- restart blocklist, |
| `mt-wizard-exports` | Config: Interactive Exports Setup Menu |
| `mt-wizard-gcp` | Config: Interactive GCP Setup Menu |
| `mt-wizard-git` | Config: Interactive Git Setup Menu |
| `mt-wizard-minikube` | Config: Interactive Minikube Configuration Wizard -- sets the |
| `mt-wizard-paths` | Config: Interactive Paths Setup Menu -- prompts for and persists the |
| `mt-wizard-system` | Config: Interactive System Setup Menu |

### Container Orchestration
| Command | Description |
|---|---|
| `kubectl` | Kubernetes: Core kubectl wrapper (preserves args) |

### Container Orchestration (Kubernetes) Tools
| Command | Description |
|---|---|
| `k8s-ctx` | Kubernetes: Switch the active kubectl context |
| `k8s-delete` | Kubernetes: Delete a resource, always confirmed via the destructive-op |
| `k8s-gke-connect` | Kubernetes: Fetch credentials for a live GKE cluster and switch to it |
| `k8s-ns` | Kubernetes: Get or interactively set the active namespace in the |
| `k8s-pods` | Kubernetes: List pods in a clean table |
| `k8s-restart` | Kubernetes: Trigger a rolling restart of a deployment -- the correct |
| `k8s-scale` | Kubernetes: Scale a deployment's replica count. Routed through the |
| `k8s-shell` | Kubernetes: Interactive fuzzy-finder to exec into a running pod |
| `k8s-status` | Kubernetes: Dashboard summarizing the active context -- cluster, |
| `k8s-tail` | Kubernetes: Concurrently tail logs from multiple selected pods |

### Development & Build Tools
| Command | Description |
|---|---|
| `sh-fmt-all` | Dev: Shell - Format all shell scripts in current directory (recursive) |

### Docker -> Kubernetes/Helm/Minikube Bridge
| Command | Description |
|---|---|
| `docker-deploy` | Docker->Helm bridge: Run a locally-built image on whichever cluster is |

### Docker: Container Management Utilities
| Command | Description |
|---|---|
| `docker-compose-inspect` | Docker: List each Compose service's container_name, restart policy, |
| `docker-containers` | Docker: Interactive container management console -- fzf-pick any |
| `docker-daemon` | Docker: Start, stop, restart, or check the status of the Docker daemon |
| `docker-group-start` | Docker: Start every container in a single Compose project -- 'docker |
| `docker-group-stop` | Docker: Stop every container in a single Compose project in place -- |
| `docker-health` | Docker: Diagnose an unhealthy container -- its health status and failing |
| `docker-ls` | Docker: List containers in a clean table format |
| `docker-mounts` | Docker: Find bind mounts that are not what they should be. After a Docker |
| `docker-nuke` | Docker: Aggressive cleanup of all unused containers, images, and volumes |
| `docker-reboot` | Docker: Recreate a single Compose project |
| `docker-reboot-all` | Docker: Recreate every running Docker Compose project on this host -- |
| `docker-sandbox` | Docker: Spin up a temporary, throwaway container sandbox |
| `docker-shell` | Docker: Interactive fuzzy-finder to exec into a running container |
| `docker-start-all` | Docker: Start every known Docker Compose project on this host, |
| `docker-stop-all` | Docker: Stop every running Docker Compose project on this host in |
| `docker-tail` | Docker: Concurrently tail logs from multiple selected containers |
| `docker-update` | Docker: Check a Compose project for image updates and optionally |

### Docker: Image Build, Versioning & Registry Push
| Command | Description |
|---|---|
| `docker-build` | Docker: Build an image from a Dockerfile, auto-versioning it (see |
| `docker-push` | Docker: Tag (via docker-tag) and push a locally-built image to a |
| `docker-release` | Docker: Build and push in one step -- the convenience wrapper around |
| `docker-tag` | Docker: Tag a locally-built image with a registry's fully-qualified |

### Framework: Repository Scaffolding from Blueprints
| Command | Description |
|---|---|
| `mt-blueprint` | Framework: Scaffold a new repository using standardized DevOps blueprints |

### GCP: App Engine runtime audit (read-only)
| Command | Description |
|---|---|
| `gcl-gae-runtime-audit` | GCP: Audit App Engine versions for unsupported and stale runtimes, across |

### GCP: Artifact Registry image usage (read-only)
| Command | Description |
|---|---|
| `gcl-gar-usage` | GCP: Say which Artifact Registry Docker images are used by deployed |

### GCP: Can a Member Do X? (read-only IAM check)
| Command | Description |
|---|---|
| `gcl-iam-can` | GCP: Say whether one member holds permissions on a bucket or a project: the |

### GCP: Cloud Run Plain Env Cleanup
| Command | Description |
|---|---|
| `gcl-run-env` | GCP: Finish moving a Cloud Run variable to Secret Manager: find which secret |

### GCP: Compute Engine Diagnostics (read-only)
| Command | Description |
|---|---|
| `gcl-mig-diagnose` | GCP: Diagnose a managed instance group that keeps repairing its instances: |

### GCP: Compute Engine image lineage (read-only)
| Command | Description |
|---|---|
| `gcl-image-lineage` | GCP: Show where every VM and instance template gets its boot image from, |

### GCP: Configuration & Authentication
| Command | Description |
|---|---|
| `gcl-as-sa` | GCP: Run a command as a service account without touching the active gcloud |
| `gcl-auth-check` | GCP: Check whether the active gcloud account has a usable token. Unlike |
| `gcl-config` | GCP: List active configuration properties |
| `gcl-export-vars` | GCP: Export PROJECT_ID and PROJECT_NUMBER env vars to shell |
| `gcl-get` | GCP: Print an active gcloud configuration property |
| `gcl-get-project` | GCP: Print active project ID (shortcut for `gcl-get project`) |
| `gcl-get-project-number` | GCP: Print active project Number, API call required (shortcut for `gcl-get project-number`) |
| `gcl-get-region` | GCP: Print active compute region (shortcut for `gcl-get region`) |
| `gcl-get-user` | GCP: Print active user account (shortcut for `gcl-get user`) |
| `gcl-get-zone` | GCP: Print active compute zone (shortcut for `gcl-get zone`) |
| `gcl-login` | GCP: Login to user & application default |
| `gcl-login-adc` | GCP: Login to application default only |
| `gcl-org-policies` | GCP: List org policies for a project |
| `gcl-set-project` | GCP: Switch active project |
| `gcl-update` | GCP: Update Google Cloud CLI tools |

### GCP: Dataflow job inventory (read-only)
| Command | Description |
|---|---|
| `gcl-dataflow-inventory` | GCP: Inventory the active Dataflow jobs of one or more projects, across every |

### GCP: Read-Only Cross-Project Reconnaissance
| Command | Description |
|---|---|
| `gcl-api-check` | GCP: Check whether an API is enabled across one or more projects |
| `gcl-crf-describe` | GCP: Summarise a Cloud Run function (gen2) in one or more projects: state, |
| `gcl-dataflow-describe` | GCP: Describe a single Dataflow job, or -- without needing dataflow.jobs.get -- |
| `gcl-iam-keys` | GCP: List a service account's IAM keys and its own IAM policy bindings |
| `gcl-logging-read` | GCP: Read logs with a custom filter and optional custom output format |
| `gcl-network-survey` | GCP: Read-only survey of a project's networking surface -- VPC |
| `gcl-projects-list` | GCP: List projects, optionally filtered by name and/or parent folder |
| `gcl-pubsub-map` | GCP: Map Pub/Sub topics to their subscriptions across projects: delivery |
| `gcl-redis-describe` | GCP: Describe a single Memorystore Redis instance |
| `gcl-run-compare` | GCP: Compare one Cloud Run service across projects (environments): image, |
| `gcl-run-describe` | GCP: Describe a single Cloud Run service |
| `gcl-scheduler` | GCP: List, describe, pause or resume Cloud Scheduler jobs across projects and |

### GCP: Read-Only Firestore Access
| Command | Description |
|---|---|
| `gcl-firestore` | GCP: Read Firestore documents over REST (gcloud has no document reads). |

### GCP: Read-Only Inspection Wrappers
| Command | Description |
|---|---|
| `gcl-bq-query` | GCP: Run a read-only BigQuery query. Only a single SELECT/WITH statement |
| `gcl-gcs-summary` | GCP: Summarise a GCS location -- one line per immediate prefix with its |
| `gcl-run-log-summary` | GCP: Count Cloud Run log entries by message template, by request, or by |
| `gcl-wif-describe` | GCP: Describe a Workload Identity Pool and list its providers. Read-only. |

### GCP: Read-Only Observability Wrappers
| Command | Description |
|---|---|
| `gcl-audit-changes` | GCP: List audit-log changes (who changed what) in projects over a time window. |
| `gcl-logging-search` | GCP: Count where a text term appears in Cloud Logging across projects -- |
| `gcl-metric-read` | GCP: Read Cloud Monitoring time series for a metric over a time window (gcloud |
| `gcl-monitoring-inventory` | GCP: Inventory of a project's monitoring setup: alert policies, dashboards, |
| `gcl-sku-price` | GCP: Look up Cloud Billing catalogue prices (list prices, not your |

### GCP: Resources & Services
| Command | Description |
|---|---|
| `bq-query` | GCP: Run standard SQL query in BigQuery |
| `gcl-as-json` | GCP: Run any gcloud command and output as formatted JSON |
| `gcl-crf-logs` | GCP: Tail logs of a Cloud Run Function |
| `gcl-crf-ls` | GCP: Cloud Run Functions - List functions |
| `gcl-gar-docker` | GCP: Configure Docker auth for Artifact Registry |
| `gcl-get-secret` | GCP: Read the latest payload of a secret |
| `gcl-iam-show` | GCP: View IAM policy for one or more projects, or the roles one member |
| `gcl-ps-pull` | GCP: Pull and auto-ack one message from a Pub/Sub subscription |

### GCP: Secret and Env Var Consumers (read-only)
| Command | Description |
|---|---|
| `gcl-secret-consumers` | GCP: Find the Cloud Run services and jobs and the Cloud Functions (gen1 and |

### GCP: Service Account Trust Audit (read-only)
| Command | Description |
|---|---|
| `gcl-sa-audit` | GCP: Audit who can act as each service account and Cloud Run service. |

### GCP: Unused credential audit (read-only)
| Command | Description |
|---|---|
| `gcl-credential-audit` | GCP: Audit user-managed service account keys and API keys for use. Lists each |

### GCP: VPC Network Dependency Inventory
| Command | Description |
|---|---|
| `gcl-lb-tls-audit` | GCP: Report the certificates behind every HTTPS load balancer: expiry, |
| `gcl-network-deps` | GCP: List everything in a project that still references a VPC network -- |

### GCP: VPC peering pre-flight (read-only)
| Command | Description |
|---|---|
| `gcl-peering-preflight` | GCP: Check, before peering two VPC networks, what would conflict or open up. |

### General System Utilities
| Command | Description |
|---|---|
| `mt-alias` | System: Interactively create or update an alias |
| `mt-top-files` | System: Display the top largest files in a directory |
| `mt-vcs-audit` | System: Audit VCS root for unorganized files and directories |

### Git: Activity Reports
| Command | Description |
|---|---|
| `mt-activity` | Activity: Report what you did since a date: your commits in every repository |

### Git: Bulk Repository Cloning (mt-clone)
| Command | Description |
|---|---|
| `mt-clone` | Git: Clone every repository in a source-control provider's project |

### Git: Bulk Repository Updates
| Command | Description |
|---|---|
| `mt-bulk-update` | Git: Bulk-update every local repository under VCS_ROOT -- fetches each |

### Git: Dependency Vulnerability Audit
| Command | Description |
|---|---|
| `mt-audit-deps` | Repo: Run a dependency vulnerability audit for the current directory's |
| `mt-deps-outdated` | Repo: Check whether the current directory's project has newer versions |

### Google Style Code Formatting
| Command | Description |
|---|---|
| `google-fmt` | Formats Python, Shell, and Java source according to Google Style Guides. |
| `ruff-check` | Dev: Python - Lint and format-check with Ruff without modifying any file. |

### Helm (Kubernetes Package Manager) Tools
| Command | Description |
|---|---|
| `helm-install` | Helm: Install a chart as a new release in the current namespace |
| `helm-list` | Helm: List releases in a clean table |
| `helm-repo` | Helm: Manage chart repositories -- list/add/update, mirroring |
| `helm-rollback` | Helm: Roll back a release to a previous revision, always confirmed via |
| `helm-search` | Helm: Search configured repos for a chart |
| `helm-status` | Helm: Dashboard summarizing helm's view of the active context -- CLI |
| `helm-uninstall` | Helm: Uninstall a release, always confirmed via the destructive-op |
| `helm-upgrade` | Helm: Upgrade an existing release to a new chart/version -- the |
| `helm-values` | Helm: Show the user-supplied values for a release |

### Infrastructure as Code
| Command | Description |
|---|---|
| `tf-state-summary` | Terraform: Summarise remote state in GCS without 'terraform init'. Only the |
| `tf-val-all` | Terraform: Recursively validate and scan all Terraform directories |

### Infrastructure: Conftest (OPA Policy Testing)
| Command | Description |
|---|---|
| `mt-conftest` | Conftest: Test files against OPA/Rego policies, or run the policies' |

### LLM Context & Export Utilities
| Command | Description |
|---|---|
| `mt-copy` | LLM: Copy a file or directory tree to clipboard with headers and extension filters |
| `mt-export` | LLM: Export codebase to text/zip for LLM context window using dynamic schemas |
| `mt-export-cleanup` | LLM: Safely remove stale mt-export output from EXPORT_DIR |

### MT Repo Radar - AI & Heuristic Metadata Dashboard
| Command | Description |
|---|---|
| `mt-radar` | System: Interactive AI-powered Repository Dashboard. An unfiltered |

### Minikube (Local Kubernetes Cluster) Tools
| Command | Description |
|---|---|
| `mk-addons` | Minikube: fzf-pick an addon and toggle it on/off based on its current |
| `mk-dashboard` | Minikube: Launch the Kubernetes dashboard web UI in the background via |
| `mk-delete` | Minikube: Permanently delete a local cluster and its profile, always |
| `mk-load-image` | Minikube: Load a locally-built Docker image into the cluster's |
| `mk-ssh` | Minikube: Open an interactive shell on the cluster's node -- the |
| `mk-start` | Minikube: Create (or resume) a local cluster using the configured |
| `mk-status` | Minikube: Dashboard summarizing a local cluster's lifecycle state -- |
| `mk-stop` | Minikube: Stop a local cluster without destroying it -- state is |
| `mk-tunnel` | Minikube: Open a network tunnel so LoadBalancer-type services get a |

### MyTools Documentation & Runner
| Command | Description |
|---|---|
| `mt` | MyTools: Central dispatcher -- run any framework command as `mt <name>` |
| `mt-aliases` | MyTools: List all documented shell aliases (shortcut for `mt-list --alias`) |
| `mt-cat` | MyTools: List all tools within a specific category (shortcut for `mt-list <category>`) |
| `mt-cats` | MyTools: List all available command categories (shortcut for `mt-list`) |
| `mt-config` | MyTools: Display active framework configuration variables |
| `mt-dump` | MyTools: Generate a detailed technical Markdown dump of all functions and aliases |
| `mt-funcs` | MyTools: List all documented shell functions (shortcut for `mt-list --func`) |
| `mt-fzf` | MyTools: Interactive fuzzy-finder to search for a command |
| `mt-get-version` | System: Print the current local version of the terminal profile |
| `mt-help` | MyTools: Display detailed help and source code for a command |
| `mt-list` | MyTools: List all available command categories |
| `mt-lookup` | MyTools: Search through available mytools commands with tab-completion |
| `mt-refresh-caches` | System: Forcefully clear and rebuild all background caches (.env, mytools, updates) |
| `mt-run` | MyTools: Interactive fuzzy-finder to select and execute a command |
| `mt-status` | System: Display a unified health check and status dashboard |
| `mytools` | MyTools: Primary runner and documentation index |

### Networking: Speed Test Utility
| Command | Description |
|---|---|
| `mt-speedtest` | Networking: Run an internet speed test via the Ookla Speedtest CLI, |

### Path & URL Launchers (Config-Driven)
| Command | Description |
|---|---|
| `cd-ai-workspace` | AI: Change directory to unified AI workspace |
| `cd-win-docker` | Docker: Change to Docker directory (from config.yaml) and open in Windows Explorer |
| `ide` | System: Open current directory in the default IDE (VSCode/IntelliJ) |
| `mt-dotfiles` | System: Change directory to dotfiles repository root |
| `mt-open-homepage` | System: Open dotfiles repository remote URL in default web browser |
| `win-ai-workspace` | AI: Open unified AI workspace in the platform's native file manager (shortcut for `win ai`) |
| `win-docker` | Docker: Open Docker root directory in the platform's native file manager (shortcut for `win docker`) |
| `win-sync` | System: Open sync repository in the platform's native file manager (shortcut for `win sync`) |

### Private Aliases (local-only -- never synced to the framework repo)
| Command | Description |
|---|---|
| `mt-apply` | System: Safely execute or write clipboard code without terminal paste truncation |
| `mt-cmd-history` | System: Display history of executed framework commands |

### Python Development Helpers
| Command | Description |
|---|---|
| `py-hermetic-run` | Dev: Python - Run an ad-hoc script or module with the repo's interpreter with |
| `uv-pytest` | Dev: Python - Run a uv project's pytest suite with coverage from the |

### Secrets Management
| Command | Description |
|---|---|
| `mt-add-bitbucket-secret` | System: Interactively add or update your Bitbucket API token, paired |
| `mt-add-claude-key` | AI: Interactively add or update your Claude API key |
| `mt-add-confluence-secret` | System: Interactively add or update your Confluence Cloud credentials: the |
| `mt-add-dockerhub-secret` | System: Interactively add or update your Docker Hub credentials, |
| `mt-add-gemini-key` | AI: Interactively add or update your Gemini API key |
| `mt-add-nvd-key` | Repo: Interactively add or update your NVD (National Vulnerability |
| `mt-secrets` | System: Interactive menu for managing the framework's supported |

### System & Environment Bootstrap
| Command | Description |
|---|---|
| `bootstrap` | System: Bootstrap missing dependencies (Debian/WSL via APT, macOS via Homebrew) |
| `sys-install` | System: Updates system packages and clears pending-update marker |
| `sys-update` | System: Updates system packages (APT on Debian/WSL, Homebrew on macOS) |

### System & Navigation Aliases
| Command | Description |
|---|---|
| `clip` | System: Pipe output to the system clipboard (e.g. cat file \| clip) |
| `win` | System: Open a directory in the platform's native file manager |
| `win-export` | System: Open ~/vcs/personal/exports in the platform's native file manager (shortcut for `win export`) |
| `win-vcs` | System: Open ~/vcs in the platform's native file manager (shortcut for `win vcs`) |

### System Diagnostics ("mt-doctor")
| Command | Description |
|---|---|
| `mt-doctor` | System: Diagnostic health-check for the framework's environment -- |

### System Uninstaller ("mt-uninstall")
| Command | Description |
|---|---|
| `mt-uninstall` | System: Completely remove the MT DevOps Framework from this machine -- |

### System: Interactive Master Menu
| Command | Description |
|---|---|
| `mt-menu` | System: Launch the interactive master router for the entire framework. |

### Terraform & AI Integrations
| Command | Description |
|---|---|
| `tf-ai-iam` | AI: Analyze Terraform codebase for IAM requirements and optionally generate script |

### Terraform & Kubernetes Wrappers
| Command | Description |
|---|---|
| `terraform` | Terraform: Core wrapper (preserves args) |

### Terraform Aliases
| Command | Description |
|---|---|
| `tf-clean` | Terraform: Aggressively clean local caching (.terraform, locks, plans) |
| `tf-replace` | Terraform: Replace a specific resource (Modern alternative to taint) |
| `tf-yaml` | Terraform: Execute Terraform using a YAML config file for variables |

### Utilities: Authenticated HTTP Client
| Command | Description |
|---|---|
| `mt-http` | HTTP: Make an authenticated HTTP request with curl. Credentials are passed |

### Utilities: Background Job Registry
| Command | Description |
|---|---|
| `mt-jobs` | System: List and manage MT background jobs |

### Utilities: Backup & Restore
| Command | Description |
|---|---|
| `mt-backup` | System: Create an archive backup of the current directory |
| `mt-restore` | System: Restore framework from a zip backup |

### Utilities: Centralized Framework Logging
| Command | Description |
|---|---|
| `mt-log` | System: Centralized logging for MyTools |
| `mt-logs` | System: View, filter, and manage framework logs |

### Utilities: Framework Test Runner
| Command | Description |
|---|---|
| `mt-test-all` | Testing: Run the framework's full test suite -- bats (tests/bash/) |

### Utilities: HTML Structure Checker
| Command | Description |
|---|---|
| `mt-html-check` | HTML: Validate a local HTML file for unbalanced tags and broken |

### Utilities: Local-Network Device Discovery
| Command | Description |
|---|---|
| `net-lan-devices` | Network: List the devices on the local network -- the ARP/neighbour table |

### Utilities: Temporary HTTP File Server
| Command | Description |
|---|---|
| `mt-http-server` | System: Host the current directory over a temporary HTTP server. Only |
| `mt-server-manager` | Utilities: Interactive menu to manage the single mt-http-server |

### Version Control (Git) - AI Workflows
| Command | Description |
|---|---|
| `git-ai-push-all` | Git: Auto-format, stage, generate AI commits, and push all changes |
| `mt-ai-gitignore` | AI: Generate a comprehensive .gitignore for the active repository |
| `mt-ai-readme` | AI: Generate a comprehensive README.md for the active repository |

### Version Control (Git) - Core Helpers
| Command | Description |
|---|---|
| `cd-repo-root` | Git: Change directory to the current repository's top-level root, |
| `git-clean-merged` | Git: Delete local and remote branches merged into the default branch |
| `git-create-repo` | Git: Create a new GitHub repository for the current directory and wire |
| `git-default-rebase` | Git: Fetch upstream origin and rebase current branch onto default branch |
| `git-diff-all` | Git: Show every uncommitted change (staged, unstaged and untracked files) |
| `git-new-feature` | Git: Create and checkout a new feature branch |
| `git-nuke` | Git: Hard reset local branch to upstream state and wipe untracked files |
| `git-pretty-log` | Git: Print a clean, color-coded, single-line log graph |
| `git-push-all` | Git: Stage all files, commit with provided message, and push |
| `git-raise-pr` | Git: Push current branch and raise a Pull Request (GitHub/GitLab/Bitbucket). |
| `git-review-prs` | Git: List the open pull requests for the current repo, or show the |
| `git-review-start` | Git: Quick orientation for starting a code review -- current branch |
| `git-view-remote` | Git: Open current repository remote URL in default web browser |
| `mt-git-clone` | Git: Clone a repository into a sensibly routed default location |
| `mt-grep-repos` | Git: Search file contents and/or file names across every local repo |
| `mt-repos` | Git: Scan VCS root and list all local repositories, optionally |
| `mt-repos-run` | Git: Run a git subcommand across every repo matching mt-repos' own |

### Version Control (Git) - Pre-Publication Check
| Command | Description |
|---|---|
| `git-publish-check` | Git: Check a repository's whole history before it is made public -- |

### Version Control (Git) - Profile Synchronization
| Command | Description |
|---|---|
| `mt-download-release` | System: Download a release zip from the remote repository |
| `mt-get-update` | System: Download and install profile updates from GitHub releases -- |
| `mt-migrate-symlink` | Git: One-time, idempotent cutover that replaces ~/.bash.d as a |
| `mt-push-update` | System: Sync local bash configs to terminal dotfiles repo and create a Pull Request |

### Version Control (Git) - Remote-Ref Inspection
| Command | Description |
|---|---|
| `git-remote-diff` | Git: Diff two refs -- typically two remote-tracking branches -- without |
| `git-remote-grep` | Git: Count pattern matches across one or more refs without checking |
| `git-remote-show` | Git: Show a file's content as of a specific ref without checking that |

### Version Control (Git) - Retired-Branch Audit
| Command | Description |
|---|---|
| `mt-branch-audit` | Git: Audit branches with retired names (master, develop, qa, ...) across |

### Version Control: Bitbucket Cloud API Helpers
| Command | Description |
|---|---|
| `bb-pr` | Bitbucket: List a repository's pull requests, show one pull request's |
| `bb-repo-create` | Bitbucket: Create a repository modelled on one in the same workspace (project, |

### Version Control: Bitbucket Pipelines, Environments and Variables
| Command | Description |
|---|---|
| `bb-deployments` | Bitbucket: Show deployment history -- the latest deployment of every |
| `bb-env` | Bitbucket: List or create deployment environments |
| `bb-log-search` | Bitbucket: Search the step logs of recent pipeline runs, in one or more |
| `bb-pipeline-run` | Bitbucket: Trigger a pipeline on a branch or commit -- the default pipeline |
| `bb-pipelines` | Bitbucket: List recent pipeline runs, show a run's steps, or print a |
| `bb-var` | Bitbucket: List or add pipeline variables, repository-wide or per environment. |

### Version Control: Bitbucket Repository Settings (read-only)
| Command | Description |
|---|---|
| `bb-repo-show` | Bitbucket: Show a repository's settings in one read-only view: main branch, |

### Version Control: Bitbucket variable usage across branches
| Command | Description |
|---|---|
| `bb-var-usage` | Bitbucket: Sort every repository and deployment-environment pipeline variable |

### Version Control: Confluence Cloud Read and Write Helpers
| Command | Description |
|---|---|
| `conf-folder` | Confluence: List a folder's direct children (pages, folders, ...) |
| `conf-get` | Confluence: Read a page as plain text (or raw storage-format HTML) |
| `conf-put` | Confluence: Replace a page's body (storage-format XHTML) with a new version, |
| `conf-search` | Confluence: Search with a text term or a raw CQL query |

### Windows: screenshot one window from WSL
| Command | Description |
|---|---|
| `mt-win-screenshot` | Windows: Screenshot one window of the Windows desktop from WSL, with |

### Workflow Gap / Backlog Capture
| Command | Description |
|---|---|
| `mt-suggest` | System: Quickly file a lightweight "workflow gap" issue against the |
