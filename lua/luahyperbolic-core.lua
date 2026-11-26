-----------------------------------------------------------------------
-- @module luahyperbolic-core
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

local complex = require("complex")
local m = {}
m.module = "hyper"

-- ================ MESSAGES =====================

function m._error(msg)
    error("[ERROR] " .. msg, 2)
end

function m._assert(cond, msg)
	if not cond then
		m._error(msg)
	end
end


function m._assert_in_disk(...)
    local points = {...}
    for _, z in ipairs(points) do
        if not m._in_disk(z) then
            m._error("POINT NOT IN OPEN DISK : " .. complex.__tostring(z))
        end
    end
end

function m._assert_in_closed_disk(...)
    local points = {...}
    for _, z in ipairs(points) do
        if not m._in_closed_disk(z) then
            m._error("POINT NOT IN CLOSED DISK : " .. complex.__tostring(z))
        end
    end
end


function m._coerce_assert_in_disk(...)
    local points = {complex.coerce(...)}
    m._assert_in_disk(table.unpack(points))
    return table.unpack(points)
end

function m._coerce_assert_in_closed_disk(...)
    local points = {complex.coerce(...)}
    m._assert_in_closed_disk(table.unpack(points))
    return table.unpack(points)
end

-- ================= HELPERS (EUCLIDEAN GEOM AND OTHER)

-- precision
m.EPS = 1e-10

local PI = 3.1415926535898
local random = math.random
local min = math.min
local max = math.max
local sin = math.sin
local cos = math.cos
local exp = math.exp
local log = math.log
local sqrt = math.sqrt
local abs = math.abs




-- Hyperbolic functions. math.sinh, math.cosh and math.tanh were removed in
-- Lua 5.3 (LuaTeX keeps them only through a compatibility option), so the
-- library defines the ones it needs, using only standard Lua 5.3/5.4 math.

local tanh = function(x)
	-- tanh(x) rounds to +-1 in double precision for |x| > 20;
	-- computing exp(2x) further would overflow (inf/inf = nan)
	if x > 20 then
		return 1
	elseif x < -20 then
		return -1
	end
	local e = exp(2 * x)
	return (e - 1) / (e + 1)
end

local atanh = function(x)
	return 0.5 * log((1 + x) / (1 - x))
end

local acosh = function(x)
	return log(x + sqrt(x * x - 1))
end

-- internal, shared with luahyperbolic-tikz
m._tanh = tanh




m._ensure_order = function (x, y, z, t)
	-- if the "distance" along the circle from x to y is larger than x to z, swap
	if complex.abs(x - y) > complex.abs(x - z) or complex.abs(t - z) > complex.abs(t - y) then
		return t, x
	else
		return x, t
	end
end



-- ==== EUCLIDEAN HELPERS

local euclid = {}

function euclid.interCC(c1, r1, c2, r2)
	-- intersection of the circles (c1, r1) and (c2, r2)
	local dx, dy = c2.re - c1.re, c2.im - c1.im
	local d = sqrt(dx * dx + dy * dy)
	if d < m.EPS then
		return nil
	end -- même si même rayon

	if d > r1 + r2 + m.EPS or d < abs(r1 - r2) - m.EPS then
		return nil -- no intersection
	end

	-- signed distance from c1, along c1 -> c2, to the common chord
	local a = (r1 * r1 - r2 * r2 + d * d) / (2 * d)
	local ux, uy = dx / d, dy / d
	local px, py = c1.re + a * ux, c1.im + a * uy

	if abs(d - (r1 + r2)) < m.EPS or abs(d - abs(r1 - r2)) < m.EPS then
		local p = complex(px, py) -- tangent circles: single contact point
		return p, p
	end

	local h = sqrt(max(r1 * r1 - a * a, 0))
	return complex(px - h * uy, py + h * ux), complex(px + h * uy, py - h * ux)
end

function euclid.interLC(z1, z2, c0, r)
	-- intersection of the line (z1 z2) with the circle (c0, r).
	-- The points z1 + t (z2 - z1) are returned by decreasing t:
	-- the first one lies further along the direction z1 -> z2.
	local dx, dy = z2.re - z1.re, z2.im - z1.im
	local fx, fy = z1.re - c0.re, z1.im - c0.im
	local a = dx * dx + dy * dy
	local b = 2 * (fx * dx + fy * dy)
	local c = fx * fx + fy * fy - r * r

	local disc = b * b - 4 * a * c
	if disc < -m.EPS then
		return nil
	end

	local sqrtD = sqrt(max(disc, 0))
	local t1 = (-b + sqrtD) / (2 * a)
	local t2 = (-b - sqrtD) / (2 * a)

	return complex(z1.re + t1 * dx, z1.im + t1 * dy),
		complex(z1.re + t2 * dx, z1.im + t2 * dy)
end


function euclid.interLL(a, b, c, d)
	-- intersection of the lines (ab) and (cd); nil if parallel (or equal)
	local ux, uy = b.re - a.re, b.im - a.im
	local vx, vy = d.re - c.re, d.im - c.im
	local den = ux * vy - uy * vx
	if abs(den) < m.EPS * sqrt((ux * ux + uy * uy) * (vx * vx + vy * vy)) then
		return nil
	end
	local t = ((c.re - a.re) * vy - (c.im - a.im) * vx) / den
	return complex(a.re + t * ux, a.im + t * uy)
end

-- ==== KLEIN MODEL (internal) ====
-- Used only for incidence computations (intersections, endpoints):
-- in the Klein model, geodesics are straight chords. Inputs and outputs
-- of the library always stay in the Poincaré disk.
-- Both maps fix the unit circle (ideal points).

local function to_klein(z)
	local s = 2 / (1 + z.re * z.re + z.im * z.im)
	return complex(s * z.re, s * z.im)
end

local function from_klein(k)
	local s = 1 / (1 + sqrt(max(0, 1 - k.re * k.re - k.im * k.im)))
	return complex(s * k.re, s * k.im)
end

-- ==============================

function m.randomPoint(rmin, rmax)
	-- returns random point in disk or annulus with uniform density
	rmax = rmax or 1 - m.EPS
	rmax = min(rmax, 1 - m.EPS)
	rmin = rmin or 0

	m._assert(rmin >= 0 and rmax > rmin, "randomPoint: require 0 ≤ rmin < rmax")

	local theta = 2 * PI * random()
	local u = random()
	local r = sqrt(u * (rmax ^ 2 - rmin ^ 2) + rmin ^ 2)

	return complex(r * cos(theta), r * sin(theta))
end


function m._in_disk(z)
	return complex.abs2(z) < 1 - m.EPS
end

function m._in_closed_disk(z)
	return complex.abs2(z) < 1 + m.EPS
end

function m._on_circle(z)
	return abs(complex.abs2(z) - 1) < m.EPS
end

--[[
-- not used : 
function m._in_half_plane(z)
	return z.im > m.EPS
end
]]

-- =========================================================
-- ==================== HYPERBOLIC CALCULUS ================
-- =========================================================

function m._radial_half(r)
	return r / (1 + sqrt(1 - r * r))
end

function m._radial_scale(r, t)
	return tanh(t * atanh(r))
end


function m.distance(z, w)
	z, w = m._coerce_assert_in_disk(z,w)
	-- send w to 0 and z to zz with isometry :
	local zz = (z-w)/(1-complex.conj(w)*z)
	-- return dist(zz,0) :
	return 2 * atanh(complex.abs(zz))
  -- multiplier '2' for curvature K=-1.
end


local function same_distance(A, B, C, D)
  -- Returns dist_H(A,B) == dist_H(C,D) (modulo error margin)
  -- Note : no need to commpute atanh(...)
	local phiA = m.automorphism(A,0)
	local phiC = m.automorphism(C,0)
	local BB = phiA(B)
	local DD = phiC(D)
	return abs(complex.abs2(BB) - complex.abs2(DD)) < m.EPS
end

function m._midpoint_to_origin(z)
	local r = complex.abs(z)
	if r < m.EPS then
		return complex(0, 0)
	end
	return (z / r) * m._radial_half(r)
end

function m.midpoint(a, b)
	local u = m.automorphism(a, 0)(b)
	local u_half = m._midpoint_to_origin(u)
	return m.automorphism(-a, 0)(u_half)
end

function m._metric_factor(z)
	return 2 / (1 - complex.abs2(z))
end


function m._geodesic_data(z, w)
	m._assert(complex.distinct(z, w), "geodesic_data: points z and w are identical")

	local u = w - z
	local area = z.re * w.im - z.im * w.re -- signed!
	if abs(area) < m.EPS then -- points are aligned with origin
		return {
			type = "diameter",
			center = nil,
			radius = math.huge,
			direction = (u / complex.abs(u)),
		}
	end
	local d1 = (complex.abs2(z) + 1) / 2
	local d2 = (complex.abs2(w) + 1) / 2
	local cx = (d1 * w.im - z.im * d2) / area
	local cy = (z.re * d2 - d1 * w.re) / area
	local c = complex(cx, cy)
	local R = complex.abs(c - z)
	return {
		type = "circle",
		center = c,
		radius = R,
		direction = nil,
	}
end

function m.endpoints(a, b)
	a, b = m._coerce_assert_in_closed_disk(a, b)
	m._assert(complex.distinct(a, b), "endpoints : points must be distinct")
	-- Klein model: the geodesic is the chord through the images of a and b,
	-- its ends are the ideal endpoints (fixed by the change of model).
	-- euclid.interLC returns first the end lying beyond b.
	local ahead, behind = euclid.interLC(to_klein(a), to_klein(b), complex(0, 0), 1)
	return behind, ahead
end



--[[
function m._same_geodesics(a, b, c, d)
    local aa, bb = m.endpoints(a, b)
    local cc, dd = m.endpoints(c, d)
    local sameSet = complex.isSamePair(aa,bb,cc,dd)
    return sameSet
end]]



function m.endpointsPerpendicularBisector(A, B)
	m._assert(complex.distinct(A, B), "perpendicular_bisector: A and B must be distinct")

	local M = m.midpoint(A, B)
	local phi = m.automorphism(M, 0)
	local phi_inv = m.automorphism(-M, 0)
	local A1 = phi(A)
	local u = A1 / complex.abs(A1)
	local v = complex(-u.im, u.re)
	local e1 = v
	local e2 = -v
	return phi_inv(e1), phi_inv(e2)
end

function m.endpointsAngleBisector(A, O, B)
	m._assert(complex.distinct(A, O) and complex.distinct(O, B), "angle_bisector: O must be distinct from A and B")

	local phi = m.automorphism(O, 0)
	local phi_inv = m.automorphism(-O, 0)

	local A1 = phi(A)
	local B1 = phi(B)

	local u1 = A1 / complex.abs(A1)
	local u2 = B1 / complex.abs(B1)

	local v = u1 + u2

	if v:isNear(0) then
		-- flat angle: perpendicular to common diameter
		local perp = complex(-u1.im, u1.re)
		return phi_inv(perp), phi_inv(-perp)
	end

	v = v / complex.abs(v)

	return phi_inv(v), phi_inv(-v)
end

function m._circle_to_euclidean(z0, r)
	-- returns euclidean center and radius of hyperbolic center and radius
	local rho = tanh(r / 2)
	local mod2 = complex.abs2(z0)
	local denom = 1 - rho * rho * mod2
	local c = ((1 - rho * rho) / denom) * z0
	local R = ((1 - mod2) * rho) / denom

	return c, R
end

function m.tangentVector(z, w)
	local v
	local g = m._geodesic_data(z, w)
	if g.radius == math.huge then
		v = w - z
	else
		local u = z - g.center
		v = complex(-u.im, u.re)
		if complex.scal(v, w - z) < 0 then
            v = -v
        end
	end
	return v
end

function m.angle(A, O, B)
	-- oriented angle
    local t1 = m.tangentVector(O, A)
    local t2 = m.tangentVector(O, B)
    return complex.arg(t2/t1)
end

-- =========== HYPERBOLIC ISOMETRES  =============

function m.automorphism(a, theta)
	theta = theta or 0 -- default angle = 0
	a = m._coerce_assert_in_disk(a) 
	local rot = complex.exp_i(theta)
	if a:isNear(0) then
		return function(z)
       z = m._coerce_assert_in_closed_disk(z)
			return rot * z
		end
	end
	return function(z)
		z = m._coerce_assert_in_closed_disk(z) 
		local numerator = z - a
		local denominator = 1 - complex.conj(a) * z
		return rot * (numerator / denominator)
	end
end

function m.rotation(center, theta)
	center = m._coerce_assert_in_disk(center)
	theta = theta or 0
	if abs(theta) < m.EPS then
		return function(x)
       x = m._coerce_assert_in_closed_disk(x)
			return x
		end
	end
	local phi = m.automorphism(center, 0)
	local phi_inv = m.automorphism(-center, 0)
	local rot = complex.exp_i(theta)
	return function(z)
		return phi_inv(rot * phi(z))
	end
end

function m.symmetry(center)
	return m.rotation(center, PI)
end

function m.symmetryAroundMidpoint(a, b)
	return m.rotation(m.midpoint(a, b), PI)
end

local function parabolic_fix1(theta) -- angle in rad
	local P = (1 - complex.exp_i(-theta)) / 2 -- preimage of zero
	local phi = m.automorphism(P, 0)
	local u = phi(1)
	return function(z)
		return phi(z) / u
	end
end

function m.parabolic(idealPoint, theta)
	m._assert(idealPoint:isUnit(), "parabolic : ideal point must be at infinity")
	return function(z)
		return idealPoint * parabolic_fix1(theta)(z / idealPoint)
	end
end

function m.automorphismSending(z, w)
	-- (hyperbolic)
	if z:isNear(w) then
		return function(x)
			return x
		end
	end
	local phi_z = m.automorphism(z, 0)
	local phi_w_inv = m.automorphism(-w, 0)

	return function(x)
		return phi_w_inv(phi_z(x))
	end
end

function m.automorphismFromPairs(A, B, imageA, imageB)
	m._assert(complex.distinct(A, B), "automorphism_from_pairs : startpoints must be different")
	m._assert(same_distance(A, B, imageA, imageB), "automorphism_from_pairs : distances don't match") -- or return nil ?

	if A:isNear(imageA) and B:isNear(imageB) then
		return function(z)
			return z
		end
	end

	local B1 = m.automorphism(A, 0)(B)
	local BB1 = m.automorphism(imageA, 0)(imageB)
	local u = complex.unit(BB1 / B1)

	return function(z)
		return m.automorphism(-imageA, 0)(u * m.automorphism(A, 0)(z))
	end
end

function m.rotationFromPair(O, A, imageA)
	return m.automorphismFromPairs(O, A, O, imageA)
end

function m.reflection(z1, z2)
	-- rewrite with automorphisms ? maybe  not
	local g = m._geodesic_data(z1, z2)

	if g.radius == math.huge then
		local dir = (z2-z1) / complex.abs(z2-z1)
		return function(z)
			local proj = (dir * complex.conj(z)).re * dir
			local perp = z - proj
			return proj - perp
		end
	else
		local c, R = g.center, g.radius
		return function(z)
			local u = z - c
			local v = (R * R) / complex.conj(u)
			return c + v
		end
	end
end


function m.projection(z1, z2)
	local refl = m.reflection(z1, z2)
	return function(z)
		local z_ref = refl(z)
		return m.midpoint(z, z_ref)
	end
end

function m.pointOrbit(point, func, n)
	local points = {}
	for _ = 1, n do
		point = func(point)
		table.insert(points, point)
	end
	return points
end


function m.mobiusTransformation(a, b, c, d)
	-- general Möbius transform
	return function(z)
		return (a * z + b) / (c * z + d)
	end
end

function m.distanceToLine(z, z1, z2)
	local p = (m.projection(z1, z2))(z)
	return m.distance(z, p)
end

function m._on_line(z, a, b, eps)
	eps = eps or m.EPS
	local phi = m.automorphism(a,0)
	local zz = phi(z)
	local bb = phi(b)
	return abs(complex.det(zz,bb)) < eps
end

function m._on_segment(z, a, b, eps)
	eps = eps or m.EPS
	return abs(m.distance(a,b) - m.distance(a,z) - m.distance(z,b)) < eps
end

-- ========== EXPONENTIAL MAPS (vector -> point) ==========

-- ! local ! expose as "_exp_map_at_origin" ? 
local function exp_map_at_origin(v)
	-- input : vector, output : point
	if v:isNear(0) then return complex(0,0) end

	local norm_v = complex.abs(v)
	return v / norm_v * tanh(norm_v / 2)
end

--- Exponential map at a point P
-- @param P complex
-- returns function vector->point
function m.expMap(P)
	P = complex.coerce(P)
	m._assert_in_disk(P)
	return function(vector)
		vector = complex.coerce(vector)
		if vector:isNear(0) then
			return P
		end
		local w = exp_map_at_origin(vector)
		if P:isNear(0) then
			return w
		end
		return m.automorphism(-P, 0)(w)
	end
end

-- ! local !
local function log_map_at_origin(z)
    if z:isNear(0) then
        return complex(0,0)
    end

    local norm_z = complex.abs(z)
    return z / norm_z * (2 * atanh(norm_z))
end

--- Riemannian logarithm map at a point P
-- @param P complex
-- returns function point->vector
function m.logMap(P)
    P = complex.coerce(P)
    m._assert_in_disk(P)

    return function(Q)
        Q = complex.coerce(Q)
        m._assert_in_disk(Q)

        if Q:isNear(P) then
            return complex(0, 0)
        end

        local phi = m.automorphism(P, 0)
        return log_map_at_origin(phi(Q))
    end
end



-- ============  INTERPOLATE, BARYCENTERS OF 2 POINTS =====

function m.interpolate(a, b, t)
	if a:isNear(b) then return a end
	local phi = m.automorphism(a, 0)
	local phi_inv = m.automorphism(-a, 0)

	local u = phi(b)
	local r = complex.abs(u)
	if r < m.EPS then
		return a
	end

	local r_t = m._radial_scale(r, t)
	local u_t = u * (r_t / r)

	return phi_inv(u_t)
end

function m.barycenter2(a, wa, b, wb)
	local s = wa + wb
	m._assert(abs(s) > m.EPS, "barycenter2: sum of weights must not be zero")

	local t = wb / s
	return m.interpolate(a, b, t)
end



-- ============ INTERSECTIONS ==============================

function m.interLC(z1, z2, c0, r)
	local ce, Re = m._circle_to_euclidean(c0, r)
	local g = m._geodesic_data(z1, z2)
	if g.radius == math.huge then
		return euclid.interLC(complex(0, 0), g.direction, ce, Re)
	else
		return euclid.interCC(g.center, g.radius, ce, Re)
	end
end

function m.interCC(c1, r1, c2, r2)
	local C1, R1 = m._circle_to_euclidean(c1, r1)
	local C2, R2 = m._circle_to_euclidean(c2, r2)

	return euclid.interCC(C1, R1, C2, R2)
end


function m.interLL(z1, z2, w1, w2)
	z1, z2, w1, w2 = m._coerce_assert_in_closed_disk(z1, z2, w1, w2)
	m._assert(complex.distinct(z1, z2) and complex.distinct(w1, w2),
		"interLL: the two points defining a line must be distinct")
	-- Klein model: geodesics are chords, intersect them
	local k = euclid.interLL(to_klein(z1), to_klein(z2), to_klein(w1), to_klein(w2))
	if k == nil or complex.abs2(k) >= 1 then
		return nil -- same line, or ultraparallel
	end
	local p = from_klein(k)
	if not m._in_disk(p) then
		return nil -- common ideal point: asymptotically parallel
	end
	return p
end

----------------------------------
-- TRIANGLE GEOMETRY
---------------------------------

function m.triangleCentroid(A, B, C)
	-- Intersection des trois médianes.
	-- /!\ Pas au deux tiers des médianes
	local AA = m.midpoint(B, C)
	local BB = m.midpoint(C, A)
	local centroid = m.interLL(A, AA, B, BB)
	return centroid
end


function m.triangleIncenter(A, B, C)
	m._assert(
		complex.distinct(A, B) and complex.distinct(B, C) and complex.distinct(C, A),
		"incenter: points must be distinct"
	)

	local e1, e2 = m.endpointsAngleBisector(A, B, C)
	local f1, f2 = m.endpointsAngleBisector(B, C, A)
	return m.interLL(e1, e2, f1, f2)
end

----------------
-- CAUTION : orthocenter and circumcenter do not always exist

function m.triangleCircumcenter(A, B, C)
	-- WARNING returns circumcenter or nil
	m._assert(
		complex.distinct(A, B) and complex.distinct(B, C) and complex.distinct(C, A),
		"circumcenter: points must be distinct"
	)

	local e1, e2 = m.endpointsPerpendicularBisector(A, B)
	local f1, f2 = m.endpointsPerpendicularBisector(A, C)

	return m.interLL(e1, e2, f1, f2) -- can be nil
end


function m.triangleOrthocenter(A,B,C)
	-- Faster than projecting, no midpoint:
	local AA = m.reflection(B,C)(A)
	local BB = m.reflection(C,A)(B)
	return m.interLL(A,AA,B,BB) -- can be nil
end


local function side_from_angles(opposite, other1, other2)
    if opposite == 0 then return math.huge end
    local cosh_a = (cos(opposite) + cos(other1)*cos(other2)) / (sin(other1)*sin(other2))
    return acosh(cosh_a)
end

function m.triangleWithAngles(alpha, beta, gamma)
    m._assert(alpha >= 0 and beta >= 0 and  gamma >= 0, "Angles must be >=0")
    
    m._assert(alpha + beta + gamma < math.pi,
        "Sum of angles must be less than PI")

    local angles = {alpha, beta, gamma}
    table.sort(angles, function(x,y) return x > y end)
    alpha, beta, gamma = angles[1], angles[2], angles[3]

    if alpha == 0 then
    	return complex(1,0), complex.J, complex.J^2
    end

    local A = complex(0,0)

    if beta == 0 and gamma == 0 then
        return A, complex(1, 0), complex.polar(1, alpha)
    end

    
    if gamma == 0 then 
    	local K = (cos(alpha)*cos(beta) + 1) / (sin(alpha)*sin(beta))
    	local r2 = (K - 1) / (K + 1)
    	local r = sqrt(r2)
        return A, complex(r,0), complex.polar(1,alpha)
    end

    local c = side_from_angles(gamma, alpha, beta)
    local rc = tanh(c/2)
    local b = side_from_angles(beta, gamma, alpha)
    local rb = tanh(b/2)
    local B = complex.polar(rc, 0)
    local C = complex.polar(rb, alpha)

    return A,B,C
end


-- function m.triangleWithOrderedAngles(alpha, beta, gamma)
--     local angles = {alpha, beta, gamma}
--     local phi = {1,2,3}
--     table.sort(phi, function(i,j) return angles[i] > angles[j] end)
--     local p = {}
--     p[1], p[2], p[3] = m.triangleWithAngles(angles[phi[1]], angles[phi[2]], angles[phi[3]])
--     local psi = {} -- inverse of phi
--     for i=1,3 do
--         psi[p[i]] = i
--     end
--     return p[psi[1]], p[psi[2]], p[psi[3]]
-- end

return m