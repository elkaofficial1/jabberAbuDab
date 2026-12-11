
local xmppstream = require "util.xmppstream";

describe("util.xmppstream", function()
	local function test(xml, expect_success, ex)
		local stanzas = {};
		local session = { notopen = true };
		local callbacks = {
			stream_ns = "streamns";
			stream_tag = "stream";
			default_ns = "stanzans";
			streamopened = function (_session)
				assert.are.equal(session, _session);
				assert.are.equal(session.notopen, true);
				_session.notopen = nil;
				return true;
			end;
			handlestanza = function (_session, stanza)
				assert.are.equal(session, _session);
				assert.are.equal(_session.notopen, nil);
				table.insert(stanzas, stanza);
			end;
			streamclosed = function (_session)
				assert.are.equal(session, _session);
				assert.are.equal(_session.notopen, nil);
				_session.notopen = nil;
			end;
		}
		if type(ex) == "table" then
			for k, v in pairs(ex) do
				if k ~= "_size_limit" then
					callbacks[k] = v;
				end
			end
		end
		local stream = xmppstream.new(session, callbacks, ex and ex._size_limit or nil);
		local ok, err = pcall(function ()
			assert(stream:feed(xml));
		end);

		if ok and type(expect_success) == "function" then
			expect_success(stanzas);
		end
		assert.are.equal(not not ok, not not expect_success, "Expected "..(expect_success and ("success ("..tostring(err)..")") or "failure"));
	end

	local function test_stanza(stanza, expect_success, ex)
		return test([[<stream:stream xmlns:stream="streamns" xmlns="stanzans">]]..stanza, expect_success, ex);
	end

	describe("#new()", function()
		it("should work", function()
			test([[<stream:stream xmlns:stream="streamns"/>]], true);
			test([[<stream xmlns="streamns"/>]], true);

			-- Incorrect stream tag name should be rejected
			test([[<stream1 xmlns="streamns"/>]], false);
			-- Incorrect stream namespace should be rejected
			test([[<stream xmlns="streamns1"/>]], false);
			-- Invalid XML should be rejected
			test("<>", false);

			test_stanza("<message/>", function (stanzas)
				assert.are.equal(#stanzas, 1);
				assert.are.equal(stanzas[1].name, "message");
			end);
			test_stanza("< message>>>>/>\n", false);

			test_stanza([[<x xmlns:a="b">
				<y xmlns:a="c">
					<a:z/>
				</y>
				<a:z/>
			</x>]], function (stanzas)
				assert.are.equal(#stanzas, 1);
				local s = stanzas[1];
				assert.are.equal(s.name, "x");
				assert.are.equal(#s.tags, 2);

				assert.are.equal(s.tags[1].name, "y");
				assert.are.equal(s.tags[1].attr.xmlns, nil);

				assert.are.equal(s.tags[1].tags[1].name, "z");
				assert.are.equal(s.tags[1].tags[1].attr.xmlns, "c");

				assert.are.equal(s.tags[2].name, "z");
				assert.are.equal(s.tags[2].attr.xmlns, "b");

				assert.are.equal(s.namespaces, nil);
			end);
		end);
	end);

	it("should allow an XML declaration", function ()
		test([[<?xml version="1.0" encoding="UTF-8"?><stream xmlns="streamns"/>]], true);
		test([[<?xml version="1.0" encoding="UTF-8" standalone="yes" ?><stream xmlns="streamns"/>]], true);
		test([[<?xml version="1.0" encoding="utf-8" ?><stream xmlns="streamns"/>]], true);
	end);

	it("should not accept XML versions other than 1.0", function ()
		test([[<?xml version="1.1" encoding="utf-8" ?><stream xmlns="streamns"/>]], false);
	end);

	it("should not allow a misplaced XML declaration", function ()
		test([[<stream xmlns="streamns"><?xml version="1.0" encoding="UTF-8"?></stream>]], false);
	end);

	describe("should forbid restricted XML:", function ()
		it("comments", function ()
			test_stanza("<!-- hello world -->", false);
		end);
		it("DOCTYPE", function ()
			test([[<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE stream SYSTEM "mydtd.dtd">]], false);
		end);
		it("incorrect encoding specification", function ()
			-- This is actually caught by the underlying XML parser
			test([[<?xml version="1.0" encoding="UTF-16"?><stream xmlns="streamns"/>]], false);
		end);
		it("non-UTF8 encodings: ISO-8859-1", function ()
			test([[<?xml version="1.0" encoding="ISO-8859-1"?><stream xmlns="streamns"/>]], false);
		end);
		it("non-UTF8 encodings: UTF-16", function ()
			-- <?xml version="1.0" encoding="UTF-16"?><stream xmlns="streamns"/>
			-- encoded into UTF-16
			local hx = ([[fffe3c003f0078006d006c002000760065007200730069006f006e003d00
			220031002e0030002200200065006e0063006f00640069006e0067003d00
			22005500540046002d003100360022003f003e003c007300740072006500
			61006d00200078006d006c006e0073003d00220073007400720065006100
			6d006e00730022002f003e00]]):gsub("%x%x", function (c) return string.char(tonumber(c, 16)); end);
			test(hx, false);
		end);
		it("processing instructions", function ()
			test([[<stream xmlns="streamns"><?xml-stylesheet type="text/xsl" href="style.xsl"?></stream>]], false);
		end);
	end);

	describe("limits", function ()
		local header = '<stream:stream xmlns:stream="streamns" xmlns="stanzans">';
		local function new_stream(size_limit, max_elements)
			local session = { notopen = true };
			local state = { stanzas = {}, errors = {}, opened = 0 };
			local stream = xmppstream.new(session, {
				stream_ns = "streamns";
				default_ns = "stanzans";
				streamopened = function (s)
					s.notopen = nil;
					state.opened = state.opened + 1;
				end;
				handlestanza = function (_, stanza) table.insert(state.stanzas, stanza); end;
				error = function (_, ...) table.insert(state.errors, {...}); end;
			}, size_limit, { max_elements = max_elements });
			assert(stream:feed(header));
			return stream, state, session;
		end

		-- Element limits

		it("applies the initial descendant limit", function ()
			local stream, state = new_stream(nil, 1);
			assert.is_nil(stream:feed("<message><a/><b/></message>"));
			assert.same({{"parse-error", "resource-constraint", "Stanza exceeds permitted children"}}, state.errors);
			assert.equal(0, #state.stanzas);
		end);

		for _, stanza in ipairs({"<message/>", "<message><a/></message>", "<message><a/><b/></message>"}) do
			it("accepts up to the configured number of descendants: "..stanza, function ()
				local stream, state = new_stream(nil, 2);
				assert(stream:feed(stanza));
				assert.equal(1, #state.stanzas);
				assert.equal(0, #state.errors);
			end);
		end

		it("counts descendants at every depth", function ()
			local stream, state = new_stream(nil, 2);
			assert.is_nil(stream:feed("<message><a><b><c/></b></a></message>"));
			assert.equal(0, #state.stanzas);
		end);

		it("allows zero descendants when configured with zero", function ()
			local stream, state = new_stream(nil, 0);
			assert(stream:feed("<message>text</message>"));
			assert.equal(1, #state.stanzas);
			assert.is_nil(stream:feed("<message><a/></message>"));
			assert.equal(1, #state.stanzas);
		end);

		it("starts a fresh quota for each stanza", function ()
			local stream, state = new_stream(nil, 1);
			assert(stream:feed(("<message><a/></message>"):rep(3)));
			assert.equal(3, #state.stanzas);
		end);

		it("preserves the quota when only the byte limit changes", function ()
			local stream, state = new_stream(nil, 1);
			stream:set_stanza_size_limit(20000);
			assert.is_nil(stream:feed("<message><a/><b/></message>"));
			assert.equal(0, #state.stanzas);
		end);

		it("updates the quota for subsequent stanzas", function ()
			local stream, state = new_stream(nil, 0);
			stream:set_stanza_size_limit(20000, 2);
			assert(stream:feed("<message><a/><b/></message>"));
			assert.equal(1, #state.stanzas);
			stream:set_stanza_size_limit(20000, 0);
			assert.is_nil(stream:feed("<message><a/></message>"));
			assert.equal(1, #state.stanzas);
		end);

		it("preserves the quota across resets", function ()
			local stream, state, session = new_stream(nil, 1);
			stream:reset();
			session.notopen = true;
			assert(stream:feed(header));
			assert.is_nil(stream:feed("<message><a/><b/></message>"));
			assert.equal(0, #state.stanzas);
		end);

		it("does not limit descendants when no quota is configured", function ()
			local stream, state = new_stream();
			assert(stream:feed("<message>"..("<a/>"):rep(100).."</message>"));
			assert.equal(100, #state.stanzas[1].tags);
		end);

		-- Byte limits

		for _, stanza in ipairs({
			'<message id="'..("x"):rep(100)..'"/>';
			"<message>"..("x"):rep(100).."</message>";
			"<message><![CDATA["..("x"):rep(100).."]]></message>";
			"<message>"..("<a/>"):rep(30).."</message>";
			"<message>"..("&amp;&#x1F642;\r\n"):rep(10).."</message>";
		}) do
			for _, allowance in ipairs({-1, 0, 1}) do
				it("enforces the byte limit at "..allowance.." bytes from a "..#stanza.." byte stanza", function ()
					local stream, state = new_stream(#stanza + allowance);
					local ok, err = stream:feed(stanza);
					if allowance < 0 then
						assert.is_nil(ok);
						assert.equal("stanza-too-large", err);
						assert.equal(0, #state.stanzas);
					else
						assert.truthy(ok);
						assert.is_nil(err);
						assert.equal(1, #state.stanzas);
					end
				end);
			end
		end

		it("checks a complete stream header before notifying the caller", function ()
			local session = { notopen = true };
			local opened = false;
			local stream = xmppstream.new(session, {
				stream_ns = "streamns";
				streamopened = function () opened = true; end;
			}, #header - 1);
			local ok, err = stream:feed(header);
			assert.is_nil(ok);
			assert.equal("stanza-too-large", err);
			assert.is_false(opened);
		end);

		it("accounts for a stream header even without an open callback", function ()
			local session = { notopen = true };
			local stream = xmppstream.new(session, { stream_ns = "streamns" }, 100);
			assert(stream:feed(header));
			session.notopen = nil;
			assert(stream:feed("<message>"..("x"):rep(90)));
		end);

		it("checks fragmented stanza content before delivery", function ()
			local stream, state = new_stream(100);
			assert(stream:feed("<message>"));
			local ok, err = stream:feed(("x"):rep(100).."</message>");
			assert.is_nil(ok);
			assert.equal("stanza-too-large", err);
			assert.equal(0, #state.stanzas);
		end);

		it("counts incomplete tokens toward the size limit", function ()
			local stream, state = new_stream(100);
			local ok, err = stream:feed('<message id="'..("x"):rep(100));
			assert.is_nil(ok);
			assert.equal("stanza-too-large", err);
			assert.equal(0, #state.stanzas);
		end);

		it("does not combine the sizes of separate stanzas or keepalive whitespace", function ()
			local stream, state = new_stream(100);
			assert(stream:feed(("<message/> "):rep(100)));
			assert.equal(100, #state.stanzas);
			assert(stream:feed((" "):rep(1000)));
			assert(stream:feed("<message/>"));
			assert.equal(101, #state.stanzas);
		end);

		it("delivers preceding valid stanzas but stops at an oversized one", function ()
			local stream, state = new_stream(100);
			local ok, err = stream:feed('<message id="before"/><message>'..("x"):rep(100)..'</message><message id="after"/>');
			assert.is_nil(ok);
			assert.equal("stanza-too-large", err);
			assert.equal(1, #state.stanzas);
			assert.equal("before", state.stanzas[1].attr.id);
		end);

		it("keeps a size failure terminal until reset", function ()
			local stream, state, session = new_stream(100);
			assert.is_nil(stream:feed("<message>"..("x"):rep(100)));
			local ok, err = stream:feed("</message>");
			assert.is_nil(ok);
			assert.equal("stanza-too-large", err);
			assert.equal(0, #state.stanzas);
			stream:reset();
			session.notopen = true;
			assert(stream:feed(header.."<message/>"));
			assert.equal(1, #state.stanzas);
		end);

		it("applies byte limit updates inside the SAX handlers", function ()
			local stream, state = new_stream(1000);
			stream:set_stanza_size_limit(100);
			local ok, err = stream:feed("<message>"..("x"):rep(100).."</message>");
			assert.is_nil(ok);
			assert.equal("stanza-too-large", err);
			assert.equal(0, #state.stanzas);
		end);

	end);

end);
