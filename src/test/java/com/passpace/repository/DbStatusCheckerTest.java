package com.passpace.repository;

import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;

/** [11-29] 관리자 화면 "어느 DB에 붙었나" 표시: 주소 대신 종류만 */
class DbStatusCheckerTest {

    @Test
    void 팀_도커_DB() {
        assertEquals("TEAM", DbStatusChecker.dbKind("jdbc:mariadb://db:3306/passpace_merged"));
        assertEquals("TEAM", DbStatusChecker.dbKind("jdbc:mariadb://localhost:8132/passpace_merged"));
        assertEquals("TEAM", DbStatusChecker.dbKind("jdbc:mariadb://100.112.211.106:8132/passpace_merged?useUnicode=true"));
    }

    @Test
    void 내_PC_DB() {
        assertEquals("LOCAL", DbStatusChecker.dbKind("jdbc:mariadb://localhost:3306/passpace_merged"));
        assertEquals("LOCAL", DbStatusChecker.dbKind("jdbc:mariadb://127.0.0.1/passpace_merged"));
    }

    @Test
    void 그_밖() {
        assertEquals("OTHER", DbStatusChecker.dbKind("jdbc:mariadb://192.168.0.5:3306/x"));
        assertEquals("OTHER", DbStatusChecker.dbKind("not a url"));
        assertNull(DbStatusChecker.dbKind(null));
    }
}
