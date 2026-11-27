-----------------------------------------------------------------------
-- @module luahyperbolic-tikz
-- Pure Lua hyperbolic geometry
-- 
-- License:
--   Public Domain / CC0 1.0 Universal
--   2026 Damien Mégy
--   This software is released into the public domain.
--   You may use, modify, and distribute it freely, without restriction.
-- 
-- SPDX-License-Identifier: CC0-1.0
--
-----------------------------------------------------------------------

-- ============ BEGIN MODULE "LUAHYPERBOLIC-TIKZ" ============

local complex = require("complex")
local core = require("luahyperbolic-core")
local m = {}

-- ========= SETTINGS (modifiable by the user) =========
-- Usage: hyper.tikzSettings.geodesicOptions = "thick, blue"
-- Never replace this table (m.tikzSettings = {...}): only modify its fields.
m.tikzSettings = {
	-- TikZ options (contents of the brackets in \draw[...])
	geodesicOptions   = "black",
	circleOptions     = "black",
	horocycleOptions  = "black",
	hypercycleOptions = "black",
	angleOptions      = "black",
	labelOptions      = "above left",
	pointOptions      = "white, draw=black",
	boundaryOptions   = "very thick, black",
	fillCircleOptions = "gray",
	-- other drawing settings
	pointRadius       = 0.02,          -- in picture units
	angleMarkFactor   = 1/5,           -- fraction of the smallest distance
	markingFont       = "footnotesize", -- font macro name, without backslash
	-- default scale of pictures (radius of the disk, in TikZ units: cm by default).
	-- Also the scale assumed when drawing in a tikzpicture of your own.
	scale             = 3,
}
local settings = m.tikzSettings



function m._warning(msg)
	if texio then
		texio.write_nl("[WARNING] " .. msg)
	else
		io.stderr:write("[WARNING] ", msg, "\n")
	end
end
-- ========= HELPERS (EUCLIDEAN GEOM AND OTHER)

local PI = 3.1415926535898
local deg = math.deg
local min = math.min
local max = math.max
local sin = math.sin
local cos = math.cos
local atan2 = math.atan -- Lua 5.3+: math.atan(y, x); math.atan2 was removed
local exp = math.exp
local log = math.log
local sqrt = math.sqrt
local abs = math.abs

local tanh = core._tanh


local function euclidean_circumcenter(a, b, c)
	a, b, c = complex.coerce(a, b, c)
    core._assert(abs(complex.det(b-a,c-a)) > core.EPS, "points must not be aligned")
    local ma2 = complex.abs2(a)
    local mb2 = complex.abs2(b)
    local mc2 = complex.abs2(c)
    local num = a*(mb2 - mc2) + b*(mc2 - ma2) + c*(ma2 - mb2)
    local den = a*complex.conj(b - c) + b*complex.conj(c - a) + c*complex.conj(a - b)

    return num / den
end




local function parse_points_with_options(...)
	-- errors if no point provided
	local args = { ... }
	local n = #args
	local options = nil

	if n >= 1 and type(args[n]) == "string" then
		options = args[n]
		n = n - 1
	end

	local points = {}
	for i = 1, n do
		points[i] = args[i]
	end

	core._assert(#points > 0, "parse_points_with_options : no points provided")

	return points, options
end


-- ========== TikZ API
-- Drawing functions only append lines to a Lua buffer. Nothing reaches TeX
-- before tikzEnd (or tikzPrintBuffer): if a Lua error occurs before,
-- no half-open tikzpicture is left behind.
--
-- Two ways to use it:
-- * tikzBegin{scale = 3, options = "rotate=90"} ... tikzEnd():
--   the package writes the tikzpicture, clipped to the disk, with the boundary circle;
-- * in a tikzpicture of your own (opened in LaTeX):
--   draw, then tikzPrintBuffer() to insert the drawings where you are.
--   In that case, set tikzSettings.scale to the scale of your picture.
local pictureScale = nil    -- scale of the picture opened by tikzBegin, nil when no picture is open
local pictureOptions = ""   -- other TikZ options of that picture, passed as is
local buffer = {}           -- lines drawn and not yet sent to TeX
local nbPicturesExported = 0


local function texPrint(lines)
	if tex and tex.print then  -- absent in pure Lua / texlua
		tex.print(lines)
	end
end

local function linesToString(lines)
	if #lines == 0 then return "" end
	return table.concat(lines, "\n") .. "\n"
end

-- true if a TikZ option string changes the scale (scale, xscale, yscale, x, y, cm)
local function changesScale(options)
	return options:find("%f[%w][xy]?scale%s*=") ~= nil
		or options:find("%f[%w][xy]%s*=") ~= nil
		or options:find("%f[%w]cm%s*=") ~= nil
end

-- what tikzEnd / tikzPrintBuffer would send now, as a table of lines
local function currentLines()
	if pictureScale == nil then
		return table.move(buffer, 1, #buffer, 1, {})
	end
	-- picture opened by tikzBegin: always clipped to the disk
	local options = "scale=" .. pictureScale
	if pictureOptions ~= "" then
		options = options .. ", " .. pictureOptions
	end
	local lines = {
		"\\begin{tikzpicture}[" .. options .. "]",
		"\\begin{scope}",
		"\\clip (0,0) circle (1);",
	}
	table.move(buffer, 1, #buffer, #lines + 1, lines)
	lines[#lines + 1] = "\\end{scope}"
	lines[#lines + 1] = "\\draw[" .. settings.boundaryOptions .. "] (0,0) circle (1);"
	lines[#lines + 1] = "\\end{tikzpicture}"
	return lines
end


--- opens a picture.
-- params (optional table):
--   scale   : positive number, default tikzSettings.scale
--   options : other TikZ options of the tikzpicture (string), default ""
-- Example: hyper.tikzBegin{scale = 4, options = "rotate=190"}
function m.tikzBegin(params)
	params = params or {}
	core._assert(type(params) == "table",
		'tikzBegin expects a table, e.g. tikzBegin{scale = 3, options = "rotate=90"}')
	for key in pairs(params) do
		core._assert(key == "scale" or key == "options",
			"tikzBegin: unknown key '" .. tostring(key) .. "' (expected: scale, options)")
	end
	local scale = params.scale or settings.scale
	core._assert(type(scale) == "number" and scale > 0, "tikzBegin: scale must be a positive number")
	local options = params.options or ""
	core._assert(type(options) == "string", "tikzBegin: options must be a string")
	if changesScale(options) then
		m._warning("tikzBegin: give the scale with the 'scale' key, not in 'options' (Lua would not know it)")
	end

	if pictureScale ~= nil then
		m._warning("tikzBegin: previous picture was not closed by tikzEnd, discarding it")
	elseif #buffer > 0 then
		m._warning("tikzBegin: discarding " .. #buffer
			.. " line(s) drawn outside tikzBegin/tikzEnd and never sent by tikzPrintBuffer")
	end
	pictureScale, pictureOptions = scale, options
	buffer = {}
end


--- scale of the current picture (tikzSettings.scale if no picture was opened by tikzBegin)
function m.tikzGetScale()
	return pictureScale or settings.scale
end


function m.tikzPrintf(fmt, ...)
	buffer[#buffer + 1] = string.format(fmt, ...)
end


function m.tikzClearBuffer()
	-- erases what has been drawn so far (the picture, if any, stays open)
	buffer = {}
end


--- TikZ code that tikzEnd (or tikzPrintBuffer) would send now
function m.tikzGetCode()
	return linesToString(currentLines())
end


function m.tikzExport(filename)
	-- works even without filename, for automated exports
	-- doesn't close the picture: can be used to export different steps of the same picture
	nbPicturesExported = nbPicturesExported + 1
	filename = filename or ("hyper_picture_" .. nbPicturesExported .. ".tikz")
	local f = assert(io.open(filename, "w"))
	f:write(m.tikzGetCode())
	f:close()
end


function m.tikzEnd(filename)
	core._assert(pictureScale ~= nil,
		"tikzEnd: no picture opened by tikzBegin (in your own tikzpicture, use tikzPrintBuffer)")
	if filename ~= nil then
		m.tikzExport(filename)
	end
	local lines = currentLines()
	pictureScale, pictureOptions, buffer = nil, "", {}
	texPrint(lines)
	return linesToString(lines)
end


--- sends the drawings to TeX as they are (no tikzpicture, no clipping), then empties the buffer.
-- For users who open and close their own tikzpicture.
function m.tikzPrintBuffer()
	core._assert(pictureScale == nil,
		"tikzPrintBuffer: a picture was opened by tikzBegin, close it with tikzEnd")
	local lines = buffer
	buffer = {}
	texPrint(lines)
	return linesToString(lines)
end


-- called at the end of the document by the .sty
function m._tikzCheckBufferEmpty()
	if pictureScale ~= nil then
		m._warning("a picture opened by tikzBegin was never closed by tikzEnd")
	elseif #buffer > 0 then
		m._warning(#buffer .. " line(s) drawn but never sent to TeX (missing tikzPrintBuffer?)")
	end
end




function m.tikzDefineNodes(table)
	-- table of complex numbers
	for name, z in pairs(table) do
		core._assert(z ~= nil, "nil point for " .. name)
		core._assert(z.re ~= nil and z.im ~= nil, "not a complex for " .. name)
		m.tikzPrintf("\\coordinate (%s) at (%f,%f);", name, z.re, z.im)
	end
end

-- ========== DRAW POINT(S) ==========


function m.drawPoint(z, options)
    options = options or settings.pointOptions
    -- accept nil point (circumcenter can be nil)
    if z == nil then
        m._warning("drawPoint : point is nil, aborting")
        return
    end
    z = core._coerce_assert_in_closed_disk(z)
    m.tikzPrintf("\\fill[%s] (%f,%f) circle (%f);", options, z.re, z.im, settings.pointRadius)
end


function m.drawPoints(...)
	local points, options = parse_points_with_options(...)
	options = options or settings.pointOptions

	for i = 1, #points do
		m.drawPoint(points[i], options)
	end
end



function m.drawPointOrbit(point, func, n, options)
	-- draws n points. Doesn't draw original point
	options = options or "black"
	local points = core.pointOrbit(point, func, n)

	for i, z in ipairs(points) do
		local alpha = i / #points
		m.drawPoint(z, options .. ", fill opacity=" .. alpha)
	end
end

-- ========== DRAW LINES, SEGMENTS ETC ==========

function m.drawSegment(z, w, options)
	options = options or settings.geodesicOptions
	z,w = complex.coerce(z,w)
	core._assert(z:isNot(w), "points must be distinct")
	local shape = m.tikz_shape_segment(z,w)
	m.tikzPrintf("\\draw[%s] %s;",options, shape)
end

function m.markSegment(z, w, markString)
	local size = settings.markingFont
	z,w = complex.coerce(z,w)
	core._assert(z:isNot(w), "points must be distinct")
	local shape = m.tikz_shape_segment(z,w)
	m.tikzPrintf("\\path %s node[sloped,midway,font=\\%s] {%s} ;",
	-- m.tikzPrintf("\\path[postaction={decorate,decoration={markings, mark=at position %f with {\\node[transform shape,sloped,font=\\%s] {%s};}}}] %s;",
  		shape,
  		size,
  		markString
  	)
end

function m.tikz_shape_segment(z,w)
	core._assert(z:isNot(w), "points must be distinct")
	return string.format("(%f,%f)", z.re, z.im) .. m.tikz_shape_segment_continuation(z, w)
end

function m.tikz_shape_segment_continuation(z, w)
	core._assert(z:isNot(w), "points must be distinct")
	local g = core._geodesic_data(z, w)

	-- If the geodesic is (almost) a diameter, draw straight segment
	if g.radius == math.huge or g.radius > 100 then
		return string.format(" --(%f,%f)", w.re, w.im)
	else
		local a1 = complex.arg(z - g.center)
		local a2 = complex.arg(w - g.center)
		local delta = atan2(sin(a2 - a1), cos(a2 - a1))
		local a_end = a1 + delta
		local degPerRad = 180 / PI
		return string.format(
			" arc (%f:%f:%f)",
			a1 * degPerRad,
			a_end * degPerRad,
			g.radius
		)
	end
end



function m.tikz_shape_closed_line(a,b)
  -- usage :  filling with even-odd rule
	core._assert(a:isNot(b), "points must be distinct")
	if not a:isUnit() or not b:isUnit() then
		a, b = core.endpoints(a,b)
	end
  -- the center of the circle is c = 2ab/(a+b), radius is r = | c-a |
  -- tikz limit for coordinates : 16384pt = 576 cm
  -- in order to be able to draw that entire circle, 
  -- we must have | c.re | + r < limit and | c.re | + r < limit
  -- if a+b is too small, draw a Bezier curve instead of an circle :
  local denominator = a+b
	if math.abs(denominator.re) + math.abs(denominator.im) < 1e-2 then
    -- Geodesic is almost a diameter. 
    -- Approximate by a Bezier curve with control points at one third of the diameter
		local factor = 1.1 -- ensure the border of the rectangle is strictly outside the unit circle
		a, b = factor*a, factor*b
		local c, d = b*complex(1,-2), a * complex(1,2) -- closed shape (almost a rectangle)
		return  string.format(
      "(%f,%f) .. controls (%f,%f) and (%f,%f) .. (%f,%f) -- (%f,%f) -- (%f,%f) -- cycle ",
      a.re, a.im,
      a.re/3, a.im/3,
      b.re/3, b.im/3,
      b.re, b.im,
      c.re, c.im,
      d.re, d.im)
	else
    -- draw entire circle :
		local c = 2*a*b/denominator
		local r = complex.abs(c-a)
		-- rest of the circle will be clipped 
		return  string.format("(%f,%f) circle (%f)", c.re, c.im, r)
		
	end
end



function m.drawLine(a, b, options)
	options = options or settings.geodesicOptions

	a, b = core._coerce_assert_in_closed_disk(a,b)
	core._assert(not a:isNear(b), "drawLine : points must be distinct")
	
	local end_a, end_b = core.endpoints(a,b)
	local shape = m.tikz_shape_segment(end_a,end_b)
	m.tikzPrintf("\\draw[%s] %s;", options, shape)
end


function m.drawLinesFromTable(pairs, options)
	options = options or settings.geodesicOptions
	for _, pair in ipairs(pairs) do
		m.drawLine(pair[1], pair[2], options)
	end
end

function m.drawPerpendicularThrough(P,A,B,options)
	-- perpendicular through P to geodesic (A,B)
	options = options or settings.geodesicOptions
	P, A, B = core._coerce_assert_in_closed_disk(P, A, B)
	core._assert(A:isNot(B), "A and B must be distinct")
	local H = core.projection(A,B)(P)
	core._assert(P:isNot(H), "point must not be on line")
	-- todo : fix this : should be ok.
	m.drawLine(P,H,options)
end



function m.drawPerpendicularBisector(A, B, options)
	options = options or settings.geodesicOptions
	A, B = core._coerce_assert_in_closed_disk(A, B)

	core._assert(A:isNot(B), "drawPerpendicularBisector: A and B must be distinct")

	local e1, e2 = core.endpointsPerpendicularBisector(A, B)
	m.drawLine(e1, e2, options)
end

function m.drawAngleBisector(A, O, B, options)
	options = options or settings.geodesicOptions
	A, O, B = core._coerce_assert_in_closed_disk(A, O, B)

	core._assert(complex.distinct(O,A) and complex.distinct(O,B),
		"angle_bisector: O must be distinct from A and B")

	local e1, e2 = core.endpointsAngleBisector(A, O, B)
	m.drawLine(e1, e2, options)
end

--- Draw a hyperbolic ray from two points: start at p1, through p2
function m.drawRayFromPoints(p1, p2, options)
	options = options or settings.geodesicOptions
	local _, e2 = core.endpoints(p1, p2) -- e2 is the "ahead" endpoint
	m.drawSegment(p1, e2, options)
end

m.drawRay = m.drawRayFromPoints

--- Draw a hyperbolic ray from a start point p along a tangent vector v
function m.drawRayFromVector(p, v, options)
	options = options or settings.geodesicOptions
	p = core._coerce_assert_in_disk(p)
	-- TODO : allow point at infinity (check vector direction) FIX/TEST
	local q = core.expMap(p)(v) -- move along v in hyperbolic space
	local _, e2 = core.endpoints(p, q)
	m.drawSegment(p, e2, options)
end

function m.drawLineFromVector(p, v, options)
	options = options or settings.geodesicOptions
	-- TODO : allow point at infinity
	local q = core.expMap(p)(v) -- move along v in hyperbolic space
	m.drawLine(p, q, options)
end

function m.drawTangentAt(center, point, options)
	-- draw tangent line of circle of center 'center' passing through 'point'
	options = options or settings.geodesicOptions
	center, point = core._coerce_assert_in_disk(center, point)
	local Q = core.rotation(point, PI / 2)(center)
	m.drawLine(point, Q, options)
end

-- function m.drawTangentFrom(center, radius, point)
	-- TODO !
--	return
-- end

-- ========== VECTORS =============


function m.tikz_shape_euclidean_segment(a,b)
	return string.format(
			"(%f,%f) -- (%f,%f)",a.re, a.im, b.re, b.im)
end

function m.drawVector(p, v, options)
	options = options or ""
	local norm_v = complex.abs(v)
	core._assert(norm_v > core.EPS, "drawVector : vector must not be zero")
	local u = v / norm_v
	local factor = (1 - complex.abs2(p))
	local euclid_vec = tanh(factor * norm_v / 2) * u
    local shape = m.tikz_shape_euclidean_segment(p, p+euclid_vec)
	m.tikzPrintf("\\draw[->,%s] %s;",options,shape)
end

-- ========== FOR CONVENIENCE (draw multiple objets/segments etc

function m.drawLines(...)
	local points, options = parse_points_with_options(...)
	core._assert(#points % 2 == 0, "drawLines expects  an even number of points, got " .. #points)

	for i = 1, #points, 2 do
		m.drawLine(points[i], points[i + 1], options)
	end
end

function m.drawSegments(...)
	local points, options = parse_points_with_options(...)

	core._assert(#points % 2 == 0, "drawSegments expects  an even number of points, got " .. #points)

	for i = 1, #points, 2 do
		m.drawSegment(points[i], points[i + 1], options)
	end
end

function m.markSegments(...)
	-- parameters : points and optional options string
	local points, options = parse_points_with_options(...)
	for i = 1, #points, 2 do
		m.markSegment(points[i], points[i + 1], options)
	end
end




function m.drawPolylineFromTable(points, options)
	core._assert(#points >= 2, "drawPolylineFromTable expects at least 2 points, got " .. #points)
	options = options or settings.geodesicOptions
	points = {complex.coerce(table.unpack(points))}

	local shape = m.tikz_shape_segment(points[1], points[2])
	-- if  three points or more :
	for i = 2, #points - 1 do
		shape = shape .. m.tikz_shape_segment_continuation(points[i], points[i + 1])
	end

	m.tikzPrintf("\\draw[%s] %s ;", options, shape)
end

function m.drawPolyline(...)
	local points, options = parse_points_with_options(...)
	core._assert(#points >= 2, "drawPolyline expects at least 2 points, got " .. #points)
	m.drawPolylineFromTable(points, options)
end


function m.drawPolygonFromTable(points, options)
	core._assert(#points >= 2, "drawPolygonFromTable expects at least 2 points, got " .. #points)
	options = options or settings.geodesicOptions
	points = {complex.coerce(table.unpack(points))}
	
	local shape = m.tikz_shape_segment(points[1], points[2])
	for i = 2, #points -1 do
		shape = shape .. m.tikz_shape_segment_continuation(points[i], points[i + 1])
	end
	shape = shape .. m.tikz_shape_segment_continuation(points[#points], points[1])
	shape = shape .. " -- cycle"
	m.tikzPrintf("\\draw[%s] %s ;", options, shape)
end

function m.drawPolygon(...)
	local points, options = parse_points_with_options(...)

	-- a 2-gon is a polygon
	core._assert(#points >= 2, "drawPolygon expects at least 2 points, got " .. #points)
	m.drawPolygonFromTable(points, options)
end


function m.drawTriangle(...)
	-- for convenience
	local points, options = parse_points_with_options(...)
	core._assert(#points == 3, "drawTriangle expects exactly 3 points, got " .. #points)
	m.drawPolygonFromTable(points,options)
end

function m.drawRegularPolygon(center, point, nbSides, options)
	options = options or settings.geodesicOptions
	core._assert(nbSides>1, "drawRegularPolygon : expects >=2 sides, got " .. nbSides)
	core._assert_in_disk(center)
	core._assert_in_disk(point)
	core._assert(complex.distinct(center, point), "drawRegularPolygon : center and point must be distinct")
	local rot = core.rotation(center, 2*PI/nbSides)
	local vertices = {}
	for k=1,nbSides do
		point = rot(point)
		table.insert(vertices, point)
	end
	m.drawPolygonFromTable(vertices, options)
end

-- ========== DRAW CIRCLES, SEMICIRCLES, ARCS ==========

function m.drawCircle(z0, r, options)
	options = options or settings.circleOptions
	z0 = core._coerce_assert_in_disk(z0)
	local c, R = core._circle_to_euclidean(z0, r)

	m.tikzPrintf("\\draw[%s] (%f,%f) circle (%f);", options, c.re, c.im, R)
end


function m.fillCircle(z0, r, options)
	options = options or settings.fillCircleOptions
	z0 = core._coerce_assert_in_disk(z0)
	local c, R = core._circle_to_euclidean(z0, r)

	m.tikzPrintf("\\fill[%s] (%f,%f) circle (%f);", options, c.re, c.im, R)
end


function m.drawCircleThrough(center, point, options)
	options = options or settings.circleOptions
	center, point = core._coerce_assert_in_disk(center, point)
	local r = core.distance(center, point)
	m.drawCircle(center, r, options)
end

function m.drawIncircle(A, B, C, options)
	options = options or settings.circleOptions
	A, B, C = core._coerce_assert_in_disk(A, B, C)
	local I = core.triangleIncenter(A, B, C)
	local a = core.projection(B, C)(I)
	m.drawCircleThrough(I, a, options)
end

function m.drawCircumcircle(A, B, C, options)
	options = options or settings.circleOptions
	A, B, C = core._coerce_assert_in_disk(A, B, C)
	local O = core.triangleCircumcenter(A, B, C)
	if O ~= nil then
		m.drawCircleThrough(O,A, options)
	else
		m._warning("drawCircumcircle : circumcenter does not exist")
	end
end



function m.drawArc(O, A, B, options)
	options = options or settings.circleOptions
	O, A, B = core._coerce_assert_in_disk(O, A, B)

	-- Check points are on same hyperbolic circle
	local rA = core.distance(O, A)
	local rB = core.distance(O, B)
	core._assert(abs(rA - rB) < core.EPS, "drawArc: points A and B are not on the same hyperbolic circle")

	local c, R = core._circle_to_euclidean(O, rA)

	-- Compute angles of A and B on the Euclidean circle
	local function angleOnCircle(p)
		return deg(atan2(p.im - c.im, p.re - c.re)) % 360
	end
	local a1 = angleOnCircle(A)
	local a2 = angleOnCircle(B)

	-- Keep increasing angles: TikZ arc goes from a1 to a2
	-- If a2 < a1, TikZ automatically interprets end > start as crossing 0°
	if a2 < a1 then
		a2 = a2 + 360
	end

	m.tikzPrintf("\\draw[%s] (%f,%f) ++(%f:%f) arc (%f:%f:%f);", options, c.re, c.im, a1, R, a1, a2, R)
end

function m.drawSemicircle(center, startpoint, options)
	options = options or settings.circleOptions
	local endpoint = (core.symmetry(center))(startpoint)
	m.drawArc(center, startpoint, endpoint, options)
end





-- ========== HOROCYCLES AND HYPERCYCLES

function m.drawHorocycle(idealPoint, point, options)
	options = options or settings.horocycleOptions

	core._assert(complex.isClose(complex.abs(idealPoint), 1), "drawHorocycle: ideal point must be on unit circle")
	core._assert(core._in_disk(point), "drawHorocycle: second point must be in disk")
	-- rotate :
	local w = point / idealPoint
	local x, y = w.re, w.im
	-- compute center and radius
	local a = (x ^ 2 + y ^ 2 - 1) / (2 * (x - 1))
	local r = abs(a - 1)
	local center = complex.new(a, 0)
	-- rotate back
	center = center * idealPoint

	m.tikzPrintf("\\draw[%s] (%f,%f) circle (%f);", options, center.re, center.im, r)
end


function m.drawHypercycleThrough(P, A, B, options)
	options = options or settings.hypercycleOptions
	P, A, B = complex.coerce(P, A, B)
	if not A:isUnit() or not B:isUnit() then
		A, B = core.endpoints(A, B)
	end
	if abs(complex.det(P-A, P-B)) < core.EPS then
		m.tikzPrintf("\\draw[%s] (%f,%f) -- (%f,%f);", options, A.re, A.im, B.re, B.im)
		return
	end
	local O = euclidean_circumcenter(P, A, B)
	local radius = complex.abs(O-A)
	m.tikzPrintf("\\draw[%s] (%f,%f) circle (%f);", options, O.re, O.im, radius)
end



-- ========== DRAW ANGLES, RIGHT ANGLES

function m.drawAngle(A, O, B, options, distFactor)
	distFactor = distFactor or settings.angleMarkFactor
	options = options or settings.angleOptions
	core._assert_in_disk(A)
	core._assert_in_disk(O)
	core._assert_in_disk(B)

	local dOA = core.distance(O,A)
	local dOB = core.distance(O,B)
	local minDist = min(dOA,dOB)
	local radius= minDist*distFactor
	local AA = core.interpolate(O,A,radius / dOA)
	local BB = core.interpolate(O,B,radius/ dOB)
	m.drawArc(O,AA,BB, options)
end

function m.drawRightAngle(A, O, B, options, distFactor)
	-- assumes angle(AOB) = +90 deg !
	distFactor = distFactor or settings.angleMarkFactor
	options = options or settings.angleOptions
	core._assert_in_disk(A)
	core._assert_in_disk(O)
	core._assert_in_disk(B)
	local dOA = core.distance(O,A)
	local dOB = core.distance(O,B)
	local minDist = min(dOA, dOB)
	local radius = minDist*distFactor
	local AA = core.interpolate(O,A,radius / dOA)
	local BB = core.interpolate(O,B,radius / dOB)

	local v = core.tangentVector(AA,A)*complex.I
	local w = core.tangentVector(BB,B)*(-complex.I)
	local VV = core.expMap(AA)(v)
	local WW = core.expMap(BB)(w)
	local P = core.interLL(AA,VV, BB, WW)
	-- fast&lazy : euclidean polyline instead of geodesic:
	m.tikzPrintf("\\draw[%s] (%f,%f) -- (%f,%f) -- (%f,%f);",
		options,
		AA.re, AA.im,
		P.re, P.im,
		BB.re, BB.im
	)
end

-- ========== LABEL OBJETS ==================


function m.labelPoint(z, label, options)
	options = options or settings.labelOptions
	-- accept nil point (circumcenter can be nil)
	if z == nil then
		m._warning("labelPoint : point is nil, aborting")
		return
	end
	m.tikzPrintf("\\node[%s] at (%f,%f) {%s};", options, z.re, z.im, label)
end

function m.labelPoints(...)
	-- always above left ! 
	local args = { ... }
	local n = #args
	local options = settings.labelOptions -- default : "above left"

	if n >= 3 and type(args[n]) == "string" and (n % 2 == 1) then
		options = args[n]
		n = n - 1
	end

	core._assert(n % 2 == 0, "labelPoints expects pairs: (point, label)")

	for i = 1, n, 2 do
		m.labelPoint(args[i], args[i + 1], options)
	end
end

function m.labelSegment(A, B, label, options)
	options = options or settings.labelOptions
	local midpoint = core.midpoint(A, B)
	m.labelPoint(midpoint, label,options)
end


-- ====================== MODULE END

return m
