-- Book Info Dialog Builder for OPDS Browser
-- Displays book information with download/queue actions

local BD = require("ui/bidi")
local Blitbuffer = require("ffi/blitbuffer")
local ButtonDialog = require("ui/widget/buttondialog")
local ButtonTable = require("ui/widget/buttontable")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local ImageWidget = require("ui/widget/imagewidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local InputDialog = require("ui/widget/inputdialog")
local MovableContainer = require("ui/widget/container/movablecontainer")
local RenderImage = require("ui/renderimage")
local ScrollableContainer = require("ui/widget/container/scrollablecontainer")
local Size = require("ui/size")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local TitleBar = require("ui/widget/titlebar")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local logger = require("logger")
local url = require("socket.url")
local util = require("util")
local _ = require("gettext")
local N_ = _.ngettext
local Screen = Device.screen
local T = require("ffi/util").template

local Constants = require("models.constants")
local CoverLoader = require("services.cover_loader")
local OPDSPSE = require("services.kavita")
local CatalogUtils = require("utils.catalog_utils")
local UIUtils = require("ui.utils")

local BookInfoDialog = {}

--- Format available download formats as a string
-- @param acquisitions table List of acquisition links
-- @param DownloadManager table DownloadManager module
-- @return string Formatted list of available formats
local function formatAvailableFormats(acquisitions, DownloadManager)
	local formats = {}
	for i, acquisition in ipairs(acquisitions) do
		if acquisition.count then
			-- PSE streaming
			table.insert(formats, T(N_("Stream (%1 page)", "Stream (%1 pages)", acquisition.count), acquisition.count))
		elseif acquisition.type == "borrow" then
			table.insert(formats, _("Borrow"))
		else
			local filetype = DownloadManager.getFiletype(acquisition)
			if filetype then
				table.insert(formats, CatalogUtils.formatName(acquisition, filetype))
			end
		end
	end
	if #formats == 0 then
		return _("None available")
	end
	return table.concat(formats, ", ")
end

--- Check if item has PSE streaming available
-- @param acquisitions table List of acquisitions
-- @return table|nil PSE acquisition or nil
local function getPSEAcquisition(acquisitions)
	for _, acquisition in ipairs(acquisitions) do
		if acquisition.count then
			return acquisition
		end
	end
	return nil
end

--- Get downloadable acquisitions (non-PSE, non-borrow)
-- @param acquisitions table List of acquisitions
-- @param DownloadManager table DownloadManager module
-- @return table List of downloadable acquisitions with filetype
local function getDownloadableAcquisitions(acquisitions, DownloadManager)
	local downloadable = {}
	for _, acquisition in ipairs(acquisitions) do
		if not acquisition.count and acquisition.type ~= "borrow" then
			local filetype = DownloadManager.getFiletype(acquisition)
			if filetype then
				table.insert(downloadable, {
					acquisition = acquisition,
					filetype = filetype,
				})
			end
		end
	end
	return downloadable
end

--- Show format selection dialog for download
-- @param browser table OPDSBrowser instance
-- @param item table Book item
-- @param downloadable table List of downloadable acquisitions
-- @param add_to_queue boolean If true, add to queue instead of download
-- @param parent_dialog table Parent dialog to close
local function showFormatSelectionDialog(browser, item, downloadable, add_to_queue, parent_dialog)
	local DownloadManager = require("core.download_manager")
	local buttons = {}

	for _, dl in ipairs(downloadable) do
		local text = url.unescape(dl.acquisition.title or CatalogUtils.formatName(dl.acquisition, dl.filetype))
		table.insert(buttons, {
			{
				text = text,
				callback = function()
					-- IMPORTANT: Capture filename BEFORE closing dialogs
					-- because onCloseWidget clears browser._custom_filename
					local filename = browser._custom_filename

					UIManager:close(browser.format_dialog)
					if parent_dialog then
						UIManager:close(parent_dialog)
					end

					local local_path = DownloadManager.getLocalDownloadPath(
						browser, filename, dl.filetype, dl.acquisition.href, item)

					local description = CatalogUtils.getDescription(item)
					local metadata = CatalogUtils.getBookMetadata(item)
					local library_id = DownloadManager.bookId(browser, item)

					if add_to_queue then
						DownloadManager.addToDownloadQueue(browser, {
							file     = local_path,
							url      = dl.acquisition.href,
							info     = description,
							metadata = metadata,
							catalog  = browser.root_catalog_title,
							username = browser.root_catalog_username,
							password = browser.root_catalog_password,
							library_id = library_id,
						})
					else
						DownloadManager.checkDownloadFile(browser, local_path, dl.acquisition.href,
							browser.root_catalog_username, browser.root_catalog_password,
							browser.file_downloaded_callback,
							{ description = description, metadata = metadata, library_id = library_id })
					end
				end,
			},
		})
	end

	-- Add cancel button
	table.insert(buttons, {})
	table.insert(buttons, {
		{
			text = _("Cancel"),
			callback = function()
				UIManager:close(browser.format_dialog)
			end,
		},
	})

	local title = add_to_queue and _("Select format to queue") or _("Select format to download")

	browser.format_dialog = ButtonDialog:new {
		title = title,
		buttons = buttons,
	}
	UIManager:show(browser.format_dialog)
end

--- Build the book info dialog
-- Shows book information with action buttons and cover image
-- @param browser table OPDSBrowser instance
-- @param item table Book item with acquisitions
-- @return table Dialog widget
function BookInfoDialog.build(browser, item)
	local DownloadManager = require("core.download_manager")
	local ImageLoader = require("services.image_loader")
	CoverLoader.defer(browser)
	CoverLoader.stopPrefetch(browser)
	local dialog, cover_batch, halt_cover_loading
	local dialog_closed = false

	-- Store custom filename in the browser context for this item
	-- Initialize with default filename
	local base_filename = item.title
	if item.author then
		base_filename = item.author .. " - " .. base_filename
	end
	if browser.root_catalog_raw_names then
		browser._custom_filename = nil
	else
		browser._custom_filename = browser._custom_filename or util.replaceAllInvalidChars(base_filename)
	end

	-- Get PSE and downloadable acquisitions
	local pse_acquisition = getPSEAcquisition(item.acquisitions)
	local downloadable = getDownloadableAcquisitions(item.acquisitions, DownloadManager)
	local local_file = DownloadManager.findDownloaded(browser, item, true)

	-- Dialog dimensions
	local screen_width = Screen:getWidth()
	local screen_height = Screen:getHeight()
	local dialog_width = math.floor(screen_width * 0.9)
	local dialog_height = math.floor(screen_height * 0.85)

	-- Cover image dimensions - larger for the dialog
	local cover_height = math.floor(screen_height * 0.25)
	local cover_width = math.floor(cover_height * (2 / 3)) -- book aspect ratio

	-- Cover link for full view and high-res loading
	local cover_link = item.image or item.thumbnail

	-- Function to show full cover
	local function showFullCover()
		if cover_link then
			OPDSPSE:streamPages(cover_link, 1, false,
				browser.root_catalog_username, browser.root_catalog_password, nil,
				{ basic_auth_origin = browser.root_catalog_url or false })
		end
	end

	-- Build cover widget - make it tappable
	local cover_container
	local cover_memory = CoverLoader.getMemory(browser)
	local low_res_cover = cover_memory:get(item)

	if low_res_cover or cover_link then
		-- Create the image widget (start with low-res if available, or placeholder)
		local initial_cover_widget
		if low_res_cover then
			initial_cover_widget = CoverLoader.pinWidget(cover_memory, ImageWidget:new {
				image = low_res_cover,
				width = cover_width,
				height = cover_height,
				scale_factor = 0,
				alpha = true,
				image_disposable = false, -- Don't free the menu's cover_bb
			})
		else
			-- Placeholder while loading
			initial_cover_widget = CenterContainer:new {
				dimen = Geom:new { w = cover_width, h = cover_height },
				TextWidget:new {
					text = "📖",
					face = Font:getFace("cfont", 48),
				},
			}
		end

		-- Wrap in InputContainer to make it tappable
		cover_container = InputContainer:new {
			dimen = Geom:new { w = cover_width, h = cover_height },
			initial_cover_widget,
		}
		cover_container.ges_events = {
			TapCover = {
				GestureRange:new {
					ges = "tap",
					range = cover_container.dimen,
				},
			},
		}
		function cover_container:onTapCover()
			showFullCover()
			return true
		end

		-- Load high-res cover asynchronously if we have a URL
		if cover_link then
			local function updateCoverWidget(content)
				if dialog_closed or browser.book_info_dialog ~= dialog then return end
				-- Render at higher resolution for the dialog
				local target_height = cover_height * 2 -- 2x resolution
				local target_width = cover_width * 2
				local ok, hi_res_bb = pcall(function()
					return RenderImage:renderImageData(
						content,
						#content,
						false,
						target_width,
						target_height
					)
				end)

				if dialog_closed or browser.book_info_dialog ~= dialog then
					if ok and hi_res_bb then hi_res_bb:free() end
					return
				end
				if ok and hi_res_bb then
					local release = cover_memory:add(nil, hi_res_bb)

					-- Create new high-res image widget
					local new_cover_widget = CoverLoader.pinWidget(cover_memory, ImageWidget:new {
						image = hi_res_bb,
						width = cover_width,
						height = cover_height,
						scale_factor = 0,
						alpha = true,
						image_disposable = false,
					})

					-- Update the container
					cover_container:clear()
					cover_container[1] = new_cover_widget
					release()

					-- Refresh the dialog
					UIManager:setDirty(dialog, "ui")
				end
			end

			-- Start async load
			cover_batch, halt_cover_loading = ImageLoader:loadImages(
				{ cover_link },
				function(loaded_url, content)
					updateCoverWidget(content)
				end,
				browser.root_catalog_username,
				browser.root_catalog_password,
				browser.settings and browser.settings.cover_cache_enabled ~= false,
				browser.settings and browser.settings.cover_cache_max_mb,
				browser.settings and browser.settings.cover_cache_ttl_minutes,
				browser.settings and browser.settings.cover_parallel_downloads ~= false,
				browser.root_catalog_url or false
			)
		end
	end

	-- Build info text parts
	local info_parts = {}

	-- Author
	if item.author then
		table.insert(info_parts, {
			label = _("Author"),
			value = item.author,
		})
	end

	-- Series
	local series_text = UIUtils.formatSeriesInfo(item.series, item.series_index)
	if series_text then
		table.insert(info_parts, {
			label = _("Series"),
			value = series_text,
		})
	end

	for __, detail in ipairs({
		{ _("Publisher"), item.publisher },
		{ _("Published"), item.published },
		{ _("Language"), item.language },
	}) do
		if type(detail[2]) == "string" and detail[2] ~= "" then
			table.insert(info_parts, { label = detail[1], value = detail[2] })
		end
	end

	-- Available formats
	table.insert(info_parts, {
		label = _("Formats"),
		value = formatAvailableFormats(item.acquisitions, DownloadManager),
	})

	-- Build the text info widget
	local text_width = dialog_width - cover_width - Size.padding.large * 4
	if not cover_container then
		text_width = dialog_width - Size.padding.large * 2
	end

	local info_text_parts = {}
	for __, part in ipairs(info_parts) do
		table.insert(info_text_parts, TextBoxWidget.PTF_BOLD_START .. part.label .. ":" .. TextBoxWidget.PTF_BOLD_END)
		table.insert(info_text_parts, " " .. part.value .. "\n")
	end

	local info_widget = TextBoxWidget:new {
		text = TextBoxWidget.PTF_HEADER .. table.concat(info_text_parts),
		width = text_width,
		face = Font:getFace("x_smallinfofont"),
		alignment = "left",
	}

	-- Header row with cover and info
	local header_content
	if cover_container then
		header_content = HorizontalGroup:new {
			align = "top",
			CenterContainer:new {
				dimen = Geom:new { w = cover_width + Size.padding.default, h = cover_height },
				cover_container,
			},
			HorizontalSpan:new { width = Size.padding.default },
			info_widget,
		}
	else
		header_content = info_widget
	end

	-- Description section
	local description_text = CatalogUtils.getDescription(item)
	if not description_text:find("%S") then description_text = _("No description available.") end

	-- Calculate remaining height for description
	local title_bar_height = Size.padding.large * 3 -- approximate
	local header_height = cover_container and cover_height or info_widget:getSize().h
	local button_height = Size.padding.large * 4 -- approximate for buttons
	local description_height = dialog_height - title_bar_height - header_height - button_height - Size.padding.large * 4

	local description_widget = ScrollableContainer:new {
		dimen = Geom:new {
			w = dialog_width - Size.padding.large * 2,
			h = math.max(description_height, 100),
		},
		show_parent = browser,
		VerticalGroup:new {
			align = "left",
			VerticalSpan:new { height = Size.padding.small },
			TextBoxWidget:new {
				text = TextBoxWidget.PTF_HEADER .. TextBoxWidget.PTF_BOLD_START .. _("Description") .. TextBoxWidget.PTF_BOLD_END,
				width = dialog_width - Size.padding.large * 4,
				face = Font:getFace("x_smallinfofont"),
			},
			VerticalSpan:new { height = Size.padding.small },
			TextBoxWidget:new {
				text = description_text,
				width = dialog_width - Size.padding.large * 4,
				face = Font:getFace("x_smallinfofont"),
				alignment = "left",
			},
		},
	}

	-- Build buttons
	local buttons_table = {}

	-- A book that is on the device opens from here; downloading it again stays possible.
	if local_file then
		local suffix = util.getFileNameSuffix(local_file)
		table.insert(buttons_table, {
			{
				text = suffix ~= "" and T(_("Open (%1)"), suffix:upper()) or _("Open"),
				callback = function()
					UIManager:close(browser.book_info_dialog)
					browser:openLocalBook(local_file)
				end,
			},
		})
	end

	-- Row 1: Stream buttons (if PSE available)
	if pse_acquisition then
		local stream_row = {
			{
				text = Constants.ICONS.STREAM_START .. " " .. _("Stream"),
				callback = function()
					UIManager:close(browser.book_info_dialog)
					OPDSPSE:openBook(browser, item, pse_acquisition)
				end,
			},
			{
				text = _("Stream from page") .. " " .. Constants.ICONS.STREAM_NEXT,
				callback = function()
					UIManager:close(browser.book_info_dialog)
					OPDSPSE:openBook(browser, item, pse_acquisition, true)
				end,
			},
		}

		if pse_acquisition.last_read then
			table.insert(buttons_table, stream_row)
			table.insert(buttons_table, {
				{
					text = Constants.ICONS.STREAM_RESUME .. " " .. T(_("Resume (%1)"), pse_acquisition.last_read),
					callback = function()
						UIManager:close(browser.book_info_dialog)
						OPDSPSE:openBook(browser, item, pse_acquisition, false, true)
					end,
				},
			})
		else
			table.insert(buttons_table, stream_row)
		end
	end

	-- Row 2: Download and Queue buttons
	if #downloadable > 0 then
		local action_row = {}

		-- Download button
		if #downloadable == 1 then
			local dl = downloadable[1]
			table.insert(action_row, {
				text = Constants.ICONS.DOWNLOAD .. " " .. T(_("Download (%1)"), CatalogUtils.formatName(dl.acquisition, dl.filetype)),
				callback = function()
					-- Capture filename BEFORE closing dialog
					local filename = browser._custom_filename
					UIManager:close(browser.book_info_dialog)
					local local_path = DownloadManager.getLocalDownloadPath(
						browser, filename, dl.filetype, dl.acquisition.href, item)
					DownloadManager.checkDownloadFile(browser, local_path, dl.acquisition.href,
						browser.root_catalog_username, browser.root_catalog_password,
						browser.file_downloaded_callback, {
							description = CatalogUtils.getDescription(item),
							metadata = CatalogUtils.getBookMetadata(item),
							library_id = DownloadManager.bookId(browser, item),
						})
				end,
			})
		else
			table.insert(action_row, {
				text = Constants.ICONS.DOWNLOAD .. " " .. _("Download…"),
				callback = function()
					showFormatSelectionDialog(browser, item, downloadable, false, browser.book_info_dialog)
				end,
			})
		end

		-- Add to queue button
		if #downloadable == 1 then
			local dl = downloadable[1]
			table.insert(action_row, {
				text = "+" .. " " .. _("Queue"),
				callback = function()
					-- Capture filename BEFORE closing dialog
					local filename = browser._custom_filename
					UIManager:close(browser.book_info_dialog)
					local local_path = DownloadManager.getLocalDownloadPath(
						browser, filename, dl.filetype, dl.acquisition.href, item)
					DownloadManager.addToDownloadQueue(browser, {
						file     = local_path,
						url      = dl.acquisition.href,
						info     = CatalogUtils.getDescription(item),
						metadata = CatalogUtils.getBookMetadata(item),
						catalog  = browser.root_catalog_title,
						username = browser.root_catalog_username,
						password = browser.root_catalog_password,
						library_id = DownloadManager.bookId(browser, item),
					})
				end,
			})
		else
			table.insert(action_row, {
				text = "+" .. " " .. _("Queue…"),
				callback = function()
					showFormatSelectionDialog(browser, item, downloadable, true, browser.book_info_dialog)
				end,
			})
		end

		table.insert(buttons_table, action_row)
	end

	-- Row 3: Additional options
	local options_row = {}

	-- View full cover button (only if cover exists)
	if cover_link then
		table.insert(options_row, {
			text = _("Full Cover"),
			callback = showFullCover,
		})
	end

	-- Download options button
	table.insert(options_row, {
		text = _("Options…"),
		callback = function()
			BookInfoDialog.showDownloadOptionsDialog(browser, item)
		end,
	})

	-- Close button
	table.insert(options_row, {
		text = _("Close"),
		callback = function()
			UIManager:close(browser.book_info_dialog)
		end,
	})

	if #options_row > 0 then
		table.insert(buttons_table, options_row)
	end

	-- Create button table widget
	local button_table = ButtonTable:new {
		width = dialog_width - Size.padding.large * 2,
		buttons = buttons_table,
		zero_sep = true,
		show_parent = browser,
	}

	-- Main content layout
	local content = VerticalGroup:new {
		align = "center",
		VerticalSpan:new { height = Size.padding.default },
		header_content,
		VerticalSpan:new { height = Size.padding.default },
		description_widget,
		VerticalSpan:new { height = Size.padding.default },
		button_table,
	}

	-- Title bar
	local title_bar = TitleBar:new {
		title = item.title or _("Book Information"),
		fullscreen = true,
		width = dialog_width,
		with_bottom_line = true,
		bottom_line_color = Blitbuffer.COLOR_DARK_GRAY,
		bottom_line_h_padding = Size.padding.large,
		close_callback = function()
			UIManager:close(browser.book_info_dialog)
		end,
		show_parent = browser,
	}

	-- Frame the content
	local content_frame = FrameContainer:new {
		padding = Size.padding.default,
		padding_top = 0,
		margin = 0,
		bordersize = 0,
		background = Blitbuffer.COLOR_WHITE,
		content,
	}

	-- Complete dialog layout
	local dialog_frame = FrameContainer:new {
		radius = Size.radius.window,
		bordersize = Size.border.window,
		background = Blitbuffer.COLOR_WHITE,
		padding = 0,
		margin = 0,
		VerticalGroup:new {
			align = "center",
			title_bar,
			content_frame,
		},
	}

	-- Create the dialog as an InputContainer for gesture handling
	browser.book_info_dialog = InputContainer:new {
		ignore_events = { "swipe", "pan", "pan_release" },
	}
	dialog = browser.book_info_dialog
	browser.book_info_dialog.dimen = Geom:new {
		w = dialog_width,
		h = dialog_height,
	}
	browser.book_info_dialog.movable = MovableContainer:new {
		dialog_frame,
	}
	browser.book_info_dialog[1] = CenterContainer:new {
		dimen = Geom:new {
			w = screen_width,
			h = screen_height,
		},
		browser.book_info_dialog.movable,
	}

	-- The dialog did not exist yet where the table was built; FocusManager repaints show_parent.
	button_table.show_parent = browser.book_info_dialog

	function dialog:handleEvent(event)
		if event.handler == "onKeyPress" or event.handler == "onKeyRepeat"
			or event.handler == "onGesture" or event.handler == "onFocusMove" then
			CoverLoader.defer(browser)
			if cover_batch then cover_batch:defer() end
		end
		return InputContainer.handleEvent(self, event)
	end

	if Device:hasKeys() then
		browser.book_info_dialog.key_events = {
			Close = { { Device.input.group.Back } },
		}
	end

	-- Add close on tap outside
	browser.book_info_dialog.ges_events = {
		TapClose = {
			GestureRange:new {
				ges = "tap",
				range = Geom:new {
					x = 0, y = 0,
					w = screen_width,
					h = screen_height,
				},
			},
		},
	}

	function browser.book_info_dialog:onTapClose(arg, ges)
		if ges.pos:notIntersectWith(self.movable.dimen) then
			UIManager:close(self)
			return true
		end
		return false
	end

	function browser.book_info_dialog:onClose()
		UIManager:close(self)
		return true
	end

	function browser.book_info_dialog:onCloseWidget()
		if dialog_closed then return end
		dialog_closed = true
		if halt_cover_loading then
			halt_cover_loading()
			halt_cover_loading = nil
		end
		-- Clean up custom filename when dialog closes
		if browser.book_info_dialog == self then
			browser._custom_filename = nil
		end
		if cover_container then cover_container:clear() end
		UIManager:setDirty(nil, "ui")
	end

	return browser.book_info_dialog
end

--- Show download options dialog (folder and filename)
-- @param browser table OPDSBrowser instance
-- @param item table Book item
function BookInfoDialog.showDownloadOptionsDialog(browser, item)
	local DownloadManager = require("core.download_manager")

	-- Generate original filename for reset
	local filename_orig = item.title
	if item.author then
		filename_orig = item.author .. " - " .. filename_orig
	end
	filename_orig = util.replaceAllInvalidChars(filename_orig)

	-- Current custom filename or default
	local current_filename = browser._custom_filename or filename_orig

	local buttons = {
		{
			{
				text = _("Choose folder"),
				callback = function()
					UIManager:close(browser.options_dialog)
					require("ui/downloadmgr"):new {
						onConfirm = function(path)
							logger.dbg("Download folder set to", path)
							G_reader_settings:saveSetting("download_dir", path)
						end,
					}:chooseDir(DownloadManager.getCurrentDownloadDir(browser))
				end,
			},
		},
		{
			{
				text = _("Change filename"),
				callback = function()
					UIManager:close(browser.options_dialog)
					local dialog
					dialog = InputDialog:new {
						title = _("Enter filename"),
						input = current_filename,
						input_hint = filename_orig,
						buttons = {
							{
								{
									text = _("Cancel"),
									id = "close",
									callback = function()
										UIManager:close(dialog)
									end,
								},
								{
									text = _("Reset"),
									callback = function()
										-- Reset to original filename
										browser._custom_filename = filename_orig
										UIManager:close(dialog)
									end,
								},
								{
									text = _("Set"),
									is_enter_default = true,
									callback = function()
										local new_filename = dialog:getInputText()
										if new_filename and new_filename ~= "" then
											-- Sanitize the filename
											browser._custom_filename = util.replaceAllInvalidChars(new_filename)
											logger.dbg("Custom filename set to:", browser._custom_filename)
										end
										UIManager:close(dialog)
									end,
								},
							}
						},
					}
					UIManager:show(dialog)
					dialog:onShowKeyboard()
				end,
			},
		},
		{}, -- separator
		{
			{
				text = _("Close"),
				callback = function()
					UIManager:close(browser.options_dialog)
				end,
			},
		},
	}

	local downloadable = getDownloadableAcquisitions(item.acquisitions or {}, DownloadManager)
	local current_dir = DownloadManager.getDownloadFolder(browser, item, downloadable[1] and downloadable[1].filetype)

	browser.options_dialog = ButtonDialog:new {
		title = T(_("Download Options\n\nFolder: %1\n\nFilename: %2"), BD.dirpath(current_dir), current_filename),
		buttons = buttons,
	}
	UIManager:show(browser.options_dialog)
end

--- Show the book info dialog
-- Convenience function to build and display the dialog
-- @param browser table OPDSBrowser instance
-- @param item table Book item
function BookInfoDialog.show(browser, item)
	local dialog = BookInfoDialog.build(browser, item)
	UIManager:show(dialog)
end

return BookInfoDialog
