-- OPDS specification constants and configuration values
-- Centralized location for all plugin constants

local Constants = {
	-- OPDS MIME Types
	CATALOG_TYPE = "application/atom%+xml",
	SEARCH_TYPE = "application/opensearchdescription%+xml",
	SEARCH_TEMPLATE_TYPE = "application/atom%+xml",

	-- OPDS Relationship Types
	ACQUISITION_REL = "^http://opds%-spec%.org/acquisition",
	BORROW_REL = "http://opds-spec.org/acquisition/borrow",
	STREAM_REL = "http://vaemendis.net/opds-pse/stream",
	FACET_REL = "http://opds-spec.org/facet",

	-- What catalog requests accept: OPDS 2.0 first, then OPDS 1.x, then anything (the same as KOReader's
	-- own OPDS browser). A catalog's custom Accept header replaces it.
	CATALOG_ACCEPT = "application/opds+json, application/atom+xml;profile=opds-catalog, */*",

	-- Book types servers send that KOReader registers under another name. Each maps to the extension
	-- that is used instead, and only when KOReader can open that extension.
	MIME_EXTENSIONS = {
		["application/x-cbr"] = "cbr",
		["application/x-rar"] = "cbr",
		["application/x-rar-compressed"] = "cbr",
		["application/vnd.comicbook+rar"] = "cbr",
		["application/x-cbt"] = "cbt",
		["application/x-cb7"] = "cb7",
	},

	-- Link relations that point to a sub-catalog (a link without a rel is accepted too)
	CATALOG_REL = {
		["subsection"] = true,
		["http://opds-spec.org/subsection"] = true,
		["http://opds-spec.org/crawlable"] = true,
		["http://opds-spec.org/sort/popular"] = true,
		["http://opds-spec.org/sort/new"] = true,
	},

	-- Image Relationship Types
	IMAGE_REL = {
		["http://opds-spec.org/image"] = true,
		["http://opds-spec.org/cover"] = true,
		["x-stanza-cover-image"] = true,
	},

	THUMBNAIL_REL = {
		["http://opds-spec.org/image/thumbnail"] = true,
		["http://opds-spec.org/thumbnail"] = true,
		["x-stanza-cover-image-thumbnail"] = true,
	},

	-- HTTP Status Codes
	HTTP_STATUS = {
		OK = 200,
		MOVED_PERMANENTLY = 301,
		FOUND = 302, -- Redirect
		SEE_OTHER = 303,
		NOT_MODIFIED = 304,
		TEMPORARY_REDIRECT = 307,
		PERMANENT_REDIRECT = 308,
		BAD_REQUEST = 400,
		UNAUTHORIZED = 401,
		FORBIDDEN = 403,
		NOT_FOUND = 404,
		NOT_ACCEPTABLE = 406,
		UNSUPPORTED_MEDIA_TYPE = 415,
	},

	-- Redirects followed in a row before the last one is handed back (LuaSocket's own limit)
	MAX_REDIRECTS = 5,

	-- HTTP Success Range
	HTTP_SUCCESS_MIN = 200,
	HTTP_SUCCESS_MAX = 299,

	-- Network Timeouts (in seconds)
	TIMEOUTS = {
		DEFAULT = 10,
		MAX_TIME = 30,
		IMAGE_LOAD = 10,
		IMAGE_MAX_TIME = 30,
	},

	-- Sync Settings
	SYNC = {
		DEFAULT_MAX_DOWNLOADS = 50,
		MAX_DOWNLOADS_LIMIT = 1000,
		STEP = 10,
		HOLD_STEP = 50,
		-- Time window (in seconds) to consider a file as "recently downloaded"
		-- Used to count downloads after subprocess interruption
		DOWNLOAD_FRESHNESS_SECONDS = 300, -- 5 minutes
	},

	-- UI Timing (in seconds)
	UI_TIMING = {
		NOTIFICATION_TIMEOUT = 1,
		DUPLICATE_NOTIFICATION_TIMEOUT = 3,
		DOWNLOAD_SCHEDULE_DELAY = 1,
		IMAGE_BATCH_DELAY = 0.2,
	},

	-- Cover downloads run in this many subprocesses at once; the UI polls them.
	-- Every subprocess is a fork of KOReader, so this stays low for e-readers with little memory.
	IMAGE_LOADER = {
		MAX_PARALLEL = 2,
		POLL_INTERVAL = 0.05,
		INPUT_QUIET_TIME = 0.25,
	},

	-- Cache Configuration
	CACHE_SLOTS = 20,

	-- Cover Cache Configuration
	COVER_CACHE = {
		DECODED_MAX_BYTES = 8 * 1024 * 1024,
		DEFAULT_MAX_MB = 64,
		DEFAULT_TTL_MINUTES = 720, -- 12 hours
		MIN_MAX_MB = 8,
		MAX_MAX_MB = 1024,
		MIN_TTL_MINUTES = 5,
		MAX_TTL_MINUTES = 10080, -- 7 days
	},

	-- Saved catalog pages for offline browsing (services/feed_cache.lua)
	FEED_CACHE = {
		MAX_ENTRY_BYTES = 2 * 1024 * 1024,
		DEFAULT_MAX_MB = 10,
		MIN_MAX_MB = 1,
		MAX_MAX_MB = 200,
		-- At most this many saved pages are checked with the server after they were shown
		MAX_REVALIDATE = 10,
		REVALIDATE_TIMEOUT = 60,
	},

	-- Page streams: pages fetched ahead of the reader (services/stream_prefetch.lua) and DiViNa page lists
	STREAM_PREFETCH = {
		DEFAULT_PAGES = 2,
		MAX_PAGES = 3,
		-- Raw page bytes kept for one open stream; a larger page is shown but not kept
		MAX_BYTES = 12 * 1024 * 1024,
		MAX_PAGE_BYTES = 4 * 1024 * 1024,
		MAX_MANIFEST_BYTES = 4 * 1024 * 1024,
		MAX_MANIFEST_PAGES = 5000,
	},

	-- UI Icons
	ICONS = {
		MENU = "appbar.menu",
		PLUS = "plus",
		AUTHENTICATED = "\u{f2c0}", -- Lock icon for authenticated catalogs
		SYNC_ENABLED = "\u{f46a}", -- Sync icon
		GRID_VIEW = "\u{25A6}", -- Square icon for grid view
		LIST_VIEW = "\u{2261}", -- List icon for list view
		ADD_CATALOG = "\u{f067}", -- Plus in circle
		SEARCH = "\u{f002}",  -- Search icon
		FILTER = "\u{f0b0}",  -- Filter icon
		DOWNLOAD = "\u{2B07}", -- Downwards arrow
		SELECT = "\u{2611}", -- Ballot box with check, drawn by the bundled FreeSans font
		STREAM_START = "\u{23EE}", -- Double triangle left
		STREAM_NEXT = "\u{23E9}", -- Double triangle right
		STREAM_RESUME = "\u{25B6}", -- Play triangle
		SERIES = "\u{2756}", -- Black diamond minus white X, drawn by the bundled FreeSans/FreeSerif fonts
		PIN = "\u{F08D}", -- Thumbtack, drawn by the bundled nerdfonts/symbols.ttf fallback font
	},

	-- Default Display Values
	DEFAULT_TITLE = "Unknown",
	DEFAULT_AUTHOR = "Unknown Author",
	DEFAULT_FILENAME = "<server filename>",

	-- Default Cover Size Presets
	COVER_SIZE_PRESETS = {
		{
			name = "Compact",
			description = "8 books per page",
			ratio = 0.08,
		},
		{
			name = "Regular",
			description = "6 books per page (default)",
			ratio = 0.10,
		},
		{
			name = "Large",
			description = "4 books per page",
			ratio = 0.15,
		},
		{
			name = "Extra Large",
			description = "3 books per page",
			ratio = 0.20,
		},
	},

	-- Default Cover Height Ratio
	DEFAULT_COVER_HEIGHT_RATIO = 0.10,

	-- Default Font Settings
	DEFAULT_FONT_SETTINGS = {
		title_font = "smallinfofont",
		title_size = 16,
		title_bold = true,
		info_font = "smallinfofont",
		info_size = 14,
		info_bold = false,
		info_color = "dark_gray",
		use_same_font = true,
	},

	-- Default Grid Settings
	DEFAULT_GRID_SETTINGS = {
		columns = 3,
		cover_height_ratio = 0.20,
		size_preset = "Balanced",
	},

	-- Default Grid Border Settings
	DEFAULT_GRID_BORDER_SETTINGS = {
		border_style = "none",
		border_size = 2,
		border_color = "dark_gray",
	},

	-- Default Server List
	DEFAULT_SERVERS = {
		{
			title = "Project Gutenberg",
			url = "https://m.gutenberg.org/ebooks.opds/?format=opds",
		},
		{
			title = "Standard Ebooks",
			url = "https://standardebooks.org/feeds/opds",
		},
		{
			title = "ManyBooks",
			url = "http://manybooks.net/opds/index.php",
		},
		{
			title = "Internet Archive",
			url = "https://bookserver.archive.org/",
		},
		{
			title = "textos.info (Spanish)",
			url = "https://www.textos.info/catalogo.atom",
		},
		{
			title = "Gallica (French)",
			url = "https://gallica.bnf.fr/opds",
		},
	},

	-- In-app updater (services/ota_updater.lua, ui/dialogs/update_dialog.lua)
	OTA = {
		CHECK_INTERVAL_SECONDS = 7 * 24 * 60 * 60,
		-- Wait this long after the catalog opens before the automatic check, so the UI is drawn first
		AUTO_CHECK_DELAY_SECONDS = 2,
		CHECK_BLOCK_TIMEOUT = 10,
		CHECK_TOTAL_TIMEOUT = 20,
	},
}

return Constants