package et.she.v3.service.impl;

import et.she.v3.audit.AuditService;
import et.she.v3.dto.HomeDtos;
import et.she.v3.entity.Home;
import et.she.v3.entity.HomeMember;
import et.she.v3.entity.Room;
import et.she.v3.entity.User;
import et.she.v3.errors.SheException;
import et.she.v3.repository.HomeMemberRepository;
import et.she.v3.repository.HomeRepository;
import et.she.v3.repository.RoomRepository;
import et.she.v3.repository.UserRepository;
import et.she.v3.security.AuthenticatedUser;
import et.she.v3.service.HomeService;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.Instant;
import java.util.List;
import java.util.Map;
import java.util.UUID;

@Service
@Transactional
public class HomeServiceImpl implements HomeService {

    private final HomeRepository homeRepository;
    private final RoomRepository roomRepository;
    private final HomeMemberRepository homeMemberRepository;
    private final UserRepository userRepository;
    private final AuditService auditService;
    private final et.she.v3.entitlement.EntitlementGuard entitlementGuard;
    private final et.she.v3.entitlement.QuotaLocks quotaLocks;

    public HomeServiceImpl(HomeRepository homeRepository, RoomRepository roomRepository,
                           HomeMemberRepository homeMemberRepository, UserRepository userRepository,
                           AuditService auditService,
                           et.she.v3.entitlement.EntitlementGuard entitlementGuard,
                           et.she.v3.entitlement.QuotaLocks quotaLocks) {
        this.homeRepository = homeRepository;
        this.roomRepository = roomRepository;
        this.homeMemberRepository = homeMemberRepository;
        this.userRepository = userRepository;
        this.auditService = auditService;
        this.entitlementGuard = entitlementGuard;
        this.quotaLocks = quotaLocks;
    }

    @Override
    @Transactional
    public HomeDtos.HomeResponse create(HomeDtos.CreateHomeRequest req) {
        AuthenticatedUser user = currentUser();

        // Enforcement point 7 ("create home"). Off by default. @Transactional is
        // also a correctness fix here: create() writes the home AND its OWNER
        // membership row, which previously ran in two separate transactions and
        // could leave an ownerless home if the second save failed.
        entitlementGuard.assertWithinQuota(user.userId(), "homes", "homes.max_homes");

        Home home = new Home();
        home.setTenantId(user.tenantId());
        home.setOwnerUserId(user.userId());
        home.setName(req.name());
        home.setAddress(req.address());
        home = homeRepository.save(home);

        // Auto-add owner as OWNER role in home_members
        HomeMember member = new HomeMember();
        member.setTenantId(user.tenantId());
        member.setHomeId(home.getId());
        member.setUserId(user.userId());
        member.setRole("OWNER");
        member.setGrantedByUserId(user.userId());
        homeMemberRepository.save(member);

        return toResponse(home);
    }

    @Override
    @Transactional(readOnly = true)
    public List<HomeDtos.HomeResponse> list() {
        AuthenticatedUser user = currentUser();
        // Scope to homes the current user is an active member of — NOT all homes
        // in the tenant (findAllByTenantId leaks other users' homes across B2C users).
        List<HomeMember> memberships = homeMemberRepository.findActiveByUserId(user.userId());
        if (memberships.isEmpty()) {
            return List.of();
        }
        // Keep the role from the membership rows we already loaded: resolving it
        // per home in toResponse() would be one extra query per home, and a dev
        // account can own dozens.
        Map<UUID, String> roleByHome = new java.util.HashMap<>();
        for (HomeMember m : memberships) {
            roleByHome.put(m.getHomeId(), normaliseRole(m.getRole()));
        }
        return homeRepository.findAllById(roleByHome.keySet()).stream()
                .filter(h -> h.getDeletedAt() == null)
                .sorted((a, b) -> b.getCreatedAt().compareTo(a.getCreatedAt()))
                .map(h -> toResponse(h, roleByHome.get(h.getId())))
                .toList();
    }

    @Override
    @Transactional(readOnly = true)
    public HomeDtos.HomeResponse getById(UUID id) {
        Home home = getAuthorizedHomeOrThrow(id, "GUEST");
        return toResponse(home);
    }

    @Override
    public HomeDtos.HomeResponse update(UUID id, HomeDtos.UpdateHomeRequest req) {
        Home home = getAuthorizedHomeOrThrow(id, "ADMIN");
        if (req.name() != null) home.setName(req.name());
        if (req.address() != null) home.setAddress(req.address());
        // Location automations (V43). Only overwrite what was supplied, so a
        // rename cannot wipe a captured home point.
        if (req.latitude() != null) home.setLatitude(req.latitude());
        if (req.longitude() != null) home.setLongitude(req.longitude());
        homeRepository.save(home);
        return toResponse(home);
    }

    @Override
    public void delete(UUID id) {
        Home home = getAuthorizedHomeOrThrow(id, "OWNER");
        home.setDeletedAt(Instant.now());
        homeRepository.save(home);
    }

    // =========================================================================
    // Rooms
    // =========================================================================

    @Override
    @Transactional
    public HomeDtos.RoomResponse createRoom(UUID homeId, HomeDtos.CreateRoomRequest req) {
        AuthenticatedUser user = currentUser();
        getAuthorizedHomeOrThrow(homeId, "ADMIN");
        // Quota conformance (V53): a paused home is read-only — no new rooms.
        quotaLocks.assertHomeOperable(homeId);

        Room room = new Room();
        room.setTenantId(user.tenantId());
        room.setHomeId(homeId);
        room.setName(req.name());
        room.setIcon(req.icon());
        room.setSortOrder(req.sort_order() != null ? req.sort_order() : 0);
        room = roomRepository.save(room);
        return toRoomResponse(room);
    }

    @Override
    @Transactional(readOnly = true)
    public List<HomeDtos.RoomResponse> listRooms(UUID homeId) {
        getAuthorizedHomeOrThrow(homeId, "GUEST");
        return roomRepository.findAllByHomeId(homeId).stream()
                .map(this::toRoomResponse)
                .toList();
    }

    @Override
    public HomeDtos.RoomResponse updateRoom(UUID homeId, UUID roomId, HomeDtos.UpdateRoomRequest req) {
        getAuthorizedHomeOrThrow(homeId, "ADMIN");
        Room room = roomRepository.findActiveById(roomId)
                .orElseThrow(() -> new SheException("ROOM_NOT_FOUND", "Room " + roomId + " not found", 404));
        if (!room.getHomeId().equals(homeId)) {
            throw new SheException("ROOM_NOT_FOUND", "Room does not belong to home", 404);
        }
        if (req.name() != null) room.setName(req.name());
        if (req.icon() != null) room.setIcon(req.icon());
        if (req.sort_order() != null) room.setSortOrder(req.sort_order());
        roomRepository.save(room);
        return toRoomResponse(room);
    }

    @Override
    public void deleteRoom(UUID homeId, UUID roomId) {
        getAuthorizedHomeOrThrow(homeId, "ADMIN");
        Room room = roomRepository.findActiveById(roomId)
                .orElseThrow(() -> new SheException("ROOM_NOT_FOUND", "Room " + roomId + " not found", 404));
        if (!room.getHomeId().equals(homeId)) {
            throw new SheException("ROOM_NOT_FOUND", "Room does not belong to home", 404);
        }
        room.setDeletedAt(Instant.now());
        roomRepository.save(room);
    }

    // =========================================================================
    // Members
    // =========================================================================

    @Override
    @Transactional(readOnly = true)
    public List<HomeDtos.MemberResponse> listMembers(UUID homeId) {
        getAuthorizedHomeOrThrow(homeId, "GUEST");
        return homeMemberRepository.findActiveByHomeId(homeId).stream()
                .map(m -> {
                    User u = userRepository.findById(m.getUserId()).orElse(null);
                    return new HomeDtos.MemberResponse(
                            m.getUserId(),
                            u != null ? u.getEmail() : null,
                            u != null ? u.getFullName() : null,
                            m.getRole(),
                            m.getGrantedAt().toString()
                    );
                })
                .toList();
    }

    @Override
    @Transactional
    public HomeDtos.MemberResponse addMember(UUID homeId, HomeDtos.AddMemberRequest req) {
        AuthenticatedUser user = currentUser();

        // Enforcement point 6 ("invite member"). The cap belongs to the home owner,
        // not to the person doing the inviting.
        entitlementGuard.assertWithinQuotaForHome(homeId, "members", "members.max_members");
        // Quota conformance (V53): members of a paused home stop counting
        // against the owner's quota, so inviting into one would bypass the cap.
        quotaLocks.assertHomeOperable(homeId);
        if (!req.role().matches("^(OWNER|ADMIN|MEMBER|GUEST)$")) {
            throw new SheException("VALIDATION_FAILED", "role must be OWNER|ADMIN|MEMBER|GUEST", 422);
        }
        // Privilege-escalation guard: only an OWNER can grant the OWNER role.
        getAuthorizedHomeOrThrow(homeId, "OWNER".equals(req.role()) ? "OWNER" : "ADMIN");

        // Look up user by email within the tenant
        User invitee = userRepository.findActiveByEmail(user.tenantId(), req.email())
                .orElseThrow(() -> new SheException("USER_NOT_FOUND",
                        "User " + req.email() + " not found in this tenant", 404));

        HomeMember member = new HomeMember();
        member.setTenantId(user.tenantId());
        member.setHomeId(homeId);
        member.setUserId(invitee.getId());
        member.setRole(req.role());
        member.setGrantedByUserId(user.userId());
        member = homeMemberRepository.save(member);

        // P1-19: granting access to a home is the most security-sensitive tenant action.
        auditService.record(user.tenantId(), "TENANT_ADMIN", user.userId(), "home.member.added",
                "home", homeId,
                Map.of("granted_to", invitee.getId().toString(), "email", req.email(),
                       "role", req.role()),
                null, null, null);

        return new HomeDtos.MemberResponse(invitee.getId(), invitee.getEmail(), invitee.getFullName(),
                member.getRole(), member.getGrantedAt().toString());
    }

    @Override
    public HomeDtos.MemberResponse updateMember(UUID homeId, UUID userId, HomeDtos.UpdateMemberRequest req) {
        if (!req.role().matches("^(OWNER|ADMIN|MEMBER|GUEST)$")) {
            throw new SheException("VALIDATION_FAILED", "role must be OWNER|ADMIN|MEMBER|GUEST", 422);
        }
        // Privilege-escalation guard: only an OWNER can grant the OWNER role.
        // Demoting the last OWNER is also blocked (use removeMember checks below).
        getAuthorizedHomeOrThrow(homeId, "OWNER".equals(req.role()) ? "OWNER" : "ADMIN");
        HomeMember member = homeMemberRepository.findActiveByHomeAndUser(homeId, userId)
                .orElseThrow(() -> new SheException("USER_NOT_FOUND", "Member not found", 404));
        if ("OWNER".equals(member.getRole()) && !"OWNER".equals(req.role()) && countActiveOwners(homeId) <= 1) {
            throw new SheException("RBAC_LAST_OWNER_CANNOT_LEAVE",
                    "Cannot demote the last owner — transfer ownership first", 409);
        }
        String previousRole = member.getRole();
        member.setRole(req.role());
        homeMemberRepository.save(member);

        // P1-19: a role change can be a privilege escalation — record before and after.
        auditService.record(member.getTenantId(), "TENANT_ADMIN", currentUserIdOrNull(),
                "home.member.role_changed", "home", homeId,
                Map.of("target_user", userId.toString(), "from", previousRole, "to", req.role()),
                null, null, null);

        User u = userRepository.findById(userId).orElse(null);
        return new HomeDtos.MemberResponse(userId, u != null ? u.getEmail() : null,
                u != null ? u.getFullName() : null, member.getRole(), member.getGrantedAt().toString());
    }

    @Override
    public void removeMember(UUID homeId, UUID userId) {
        getAuthorizedHomeOrThrow(homeId, "ADMIN");
        HomeMember member = homeMemberRepository.findActiveByHomeAndUser(homeId, userId)
                .orElseThrow(() -> new SheException("USER_NOT_FOUND", "Member not found", 404));
        // Only the last OWNER is protected — co-owners can be removed by an ADMIN+.
        if ("OWNER".equals(member.getRole()) && countActiveOwners(homeId) <= 1) {
            throw new SheException("RBAC_LAST_OWNER_CANNOT_LEAVE",
                    "Last owner cannot be removed — transfer ownership first", 409);
        }
        member.setRevokedAt(Instant.now());
        homeMemberRepository.save(member);

        // P1-19: revoking access.
        auditService.record(member.getTenantId(), "TENANT_ADMIN", currentUserIdOrNull(),
                "home.member.removed", "home", homeId,
                Map.of("target_user", userId.toString(), "role", String.valueOf(member.getRole())),
                null, null, null);
    }

    /** Audit rows are best-effort: never fail the audited action over an unknown actor. */
    private UUID currentUserIdOrNull() {
        try {
            return currentUser().userId();
        } catch (Exception e) {
            return null;
        }
    }

    private long countActiveOwners(UUID homeId) {
        return homeMemberRepository.findActiveByHomeId(homeId).stream()
                .filter(m -> "OWNER".equals(m.getRole()))
                .count();
    }

    // =========================================================================
    // Helpers
    // =========================================================================

    /**
     * Public authorization chokepoint for other services (e.g. OtaService).
     * Delegates to the same logic every home-scoped endpoint uses, so role rules
     * stay in exactly one place.
     */
    @Override
    @Transactional(readOnly = true)
    public void requireHomeAccess(UUID homeId, String minRole) {
        getAuthorizedHomeOrThrow(homeId, minRole);
    }

    private Home getAuthorizedHomeOrThrow(UUID homeId, String minRole) {
        AuthenticatedUser user = currentUser();
        Home home = homeRepository.findActiveById(homeId)
                .orElseThrow(() -> new SheException("HOME_NOT_FOUND", "Home " + homeId + " not found", 404));

        if (!home.getTenantId().equals(user.tenantId()) && !user.isSuperAdmin()) {
            throw new SheException("RBAC_INSUFFICIENT_ROLE", "Access denied to home in another tenant", 403);
        }

        boolean isTenantAdmin = "TENANT_ADMIN".equals(user.tenantRole()) || user.isBypassCapable();
        if (user.isSuperAdmin() || isTenantAdmin) {
            return home;
        }

        HomeMember member = homeMemberRepository.findActiveByHomeAndUser(homeId, user.userId())
                .orElseThrow(() -> new SheException("RBAC_INSUFFICIENT_ROLE", "User is not a member of this home", 403));

        if (minRole != null && !hasSufficientRole(member.getRole(), minRole)) {
            throw new SheException("RBAC_INSUFFICIENT_ROLE", "Required role: " + minRole, 403);
        }

        // Quota conformance (V53): a member paused by the owner's over-quota
        // sweep loses operational access to the home. Reads would be harmless,
        // but every operational path funnels through this check, so gating here
        // is the one place that covers them all. The owner (never counted, so
        // never locked) and tenant admins return above and never reach this.
        quotaLocks.assertMemberOperable(member.getId());
        return home;
    }

    private boolean hasSufficientRole(String userRole, String minRole) {
        int userLevel = roleLevel(userRole);
        int minLevel = roleLevel(minRole);
        return userLevel >= minLevel;
    }

    private int roleLevel(String role) {
        return switch (role != null ? role.toUpperCase() : "") {
            case "OWNER" -> 4;
            case "ADMIN" -> 3;
            case "MEMBER" -> 2;
            case "GUEST" -> 1;
            default -> 0;
        };
    }

    private HomeDtos.HomeResponse toResponse(Home h) {
        return toResponse(h, resolveCallerRole(h));
    }

    private HomeDtos.HomeResponse toResponse(Home h, String role) {
        return new HomeDtos.HomeResponse(h.getId(), h.getName(), h.getAddress(),
                h.getLatitude(), h.getLongitude(),
                h.getOwnerUserId(),
                h.getCreatedAt() != null ? h.getCreatedAt().toString() : null,
                role,
                // V53 — surfaced so the app can badge a paused home instead of
                // letting the user discover it through a 403 on the first tap.
                quotaLocks.isHomeLocked(h.getId()));
    }

    /**
     * The calling user's role in this home, for display.
     *
     * <p>Prefers the membership row, because that is what every guard actually
     * enforces ({@link #roleLevel}). The owner fallback covers a home whose
     * membership row is missing or not yet written — without it the owner of a
     * freshly created home would briefly see no role at all.
     *
     * <p>Returns null when the caller has no membership: a platform or tenant
     * admin may read any home in the tenant ({@link #getAuthorizedHomeOrThrow})
     * without being a member of it, and "GUEST" would be a lie in that case.
     */
    private String resolveCallerRole(Home h) {
        AuthenticatedUser user = currentUser();
        if (h.getOwnerUserId() != null && h.getOwnerUserId().equals(user.userId())) {
            return "OWNER";
        }
        return homeMemberRepository.findActiveByHomeAndUser(h.getId(), user.userId())
                .map(HomeMember::getRole)
                .map(HomeServiceImpl::normaliseRole)
                .orElse(null);
    }

    /** Roles are stored uppercase, but the API and the app compare on one form. */
    private static String normaliseRole(String role) {
        return role == null || role.isBlank() ? null : role.toUpperCase();
    }

    private HomeDtos.RoomResponse toRoomResponse(Room r) {
        return new HomeDtos.RoomResponse(r.getId(), r.getName(), r.getIcon(),
                r.getSortOrder(),
                r.getCreatedAt() != null ? r.getCreatedAt().toString() : null);
    }

    private AuthenticatedUser currentUser() {
        return (AuthenticatedUser) SecurityContextHolder.getContext().getAuthentication().getPrincipal();
    }
}
