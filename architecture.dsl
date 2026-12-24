workspace "Scalpin" "Repository-backed C4 map of the Scalpin trading applications." {

    !identifiers hierarchical

    model {
        administrator = person "Administrator" "Manages client accounts and monitors trading activity."
        tradingClient = person "Trading client" "Views account state and controls permitted strategy settings."

        scalpin = softwareSystem "Scalpin platform" "Standalone admin and client web pages, packaged as Android apps." {
            adminConsole = container "Admin console" "Manages accounts, settings, engine state and reports." "HTML / Capacitor"
            clientApp = container "Client control center" "Shows account state and lets a client update settings and run state." "HTML / Capacitor"
            adminTradeMonitor = container "Admin trade monitor" "Read-only trade detail view for administrators." "HTML"
            clientTradeDetails = container "Client trade details" "Read-only view of the client's reported positions and trades." "HTML"
        }

        supabase = softwareSystem "Supabase project" "Authentication, PostgREST API, database functions and PostgreSQL storage." {
            supabaseApi = container "Supabase Auth + API" "Auth, PostgREST table access and exposed database RPC functions." "Supabase"
            marketWorker = container "Simulation market worker" "Validates allowlisted simulation sessions and serves shared forex, crypto and metals snapshots." "Supabase Edge Function"
            database = container "PostgreSQL database" "Accounts, positions, trades, admins, client sessions, login failures and a shared market quote cache." "PostgreSQL" {
                tags "Database"
            }
        }

        tradingEA = softwareSystem "MetaTrader EA" "External MT4/MT5 expert advisor expected to poll settings and report trades." {
            tags "External"
        }

        marketData = softwareSystem "Market data APIs" "Binance, Twelve Data and open.er-api USD exchange rates used by simulation." {
            tags "External"
        }

        sourceRepository = softwareSystem "Git repository" "Contains the HTML pages, SQL setup, Capacitor configuration and workflows." {
            tags "External"
        }

        githubActions = softwareSystem "GitHub Actions" "Builds admin and client debug APKs for testing and signed Android App Bundles for Google Play releases." {
            tags "External"
        }

        codemagic = softwareSystem "Codemagic" "Builds debug APKs for the admin and client Android apps." {
            tags "External"
        }

        administrator -> scalpin.adminConsole "Manages accounts and trading state"
        administrator -> scalpin.adminTradeMonitor "Reviews client trades"
        tradingClient -> scalpin.clientApp "Views state and changes permitted settings"
        tradingClient -> scalpin.clientTradeDetails "Reviews reported trades"

        scalpin.adminConsole -> supabase.supabaseApi "Authenticates and reads/writes account data via REST"
        scalpin.adminTradeMonitor -> supabase.supabaseApi "Authenticates and reads account/trade tables"
        scalpin.clientApp -> supabase.supabaseApi "Calls client_login, client_state, client_save_settings and client_set_run"
        scalpin.clientApp -> supabase.marketWorker "Requests shared quotes during an allowlisted simulation"
        scalpin.clientTradeDetails -> supabase.supabaseApi "Calls client_login and client_state"
        supabase.supabaseApi -> supabase.database "Reads/writes tables and executes SQL functions"
        supabase.marketWorker -> supabase.supabaseApi "Validates the session and claims or publishes the shared quote cache"

        tradingEA -> supabase.supabaseApi "Calls ea_poll for commands and ea_report to submit reports"
        scalpin.clientApp -> marketData "Requests market prices for the client page"
        supabase.marketWorker -> marketData "Fetches forex, crypto and optional silver quotes for the shared cache"

        sourceRepository -> githubActions "Provides tracked source to the workflow"
        githubActions -> scalpin.adminConsole "Builds debug APKs and signed Play App Bundles from admin-index.html"
        githubActions -> scalpin.clientApp "Builds debug APKs and signed Play App Bundles from client-index.html"
        sourceRepository -> codemagic "Provides tracked source and codemagic.yaml"
        codemagic -> scalpin.adminConsole "Builds a debug APK from admin-index.html"
        codemagic -> scalpin.clientApp "Builds a debug APK from client-index.html"
    }

    views {
        systemContext scalpin "SystemContext" {
            include *
            autoLayout lr
        }

        container scalpin "Containers" {
            include *
            autoLayout lr
        }

        styles {
            element "Person" {
                shape person
            }
            element "Database" {
                shape cylinder
            }
            element "External" {
                background #5b6f79
                color #ffffff
            }
        }
    }
}
