package com.utar.attendance.utar_attendance_app;

import android.util.Base64;
import java.nio.charset.StandardCharsets;
import javax.crypto.Cipher;
import javax.crypto.SecretKey;
import javax.crypto.SecretKeyFactory;
import javax.crypto.spec.IvParameterSpec;
import javax.crypto.spec.PBEKeySpec;
import javax.crypto.spec.PBEParameterSpec;
import javax.crypto.spec.SecretKeySpec;

/**
 * Exact replica of HiHive 2.1.3 cryptography from com.slc.hihive.community.C5163e.
 * Implements AES-128-CBC (fixed 16-byte ASCII zero IV) and PBEWithMD5AndDES login cipher.
 */
public final class HiHiveCrypto {
    private static final String AES_FIXED_IV = "0000000000000000";
    private static final byte[] PBE_SALT = new byte[] {
        (byte) -78, (byte) 18, (byte) -43, (byte) -78,
        (byte) 68, (byte) 33, (byte) -61, (byte) -61
    };
    private static final int PBE_ITERATIONS = 10;

    private HiHiveCrypto() {}

    public static String aesEncrypt(String plainText, String key) throws Exception {
        byte[] keyBytes = key.getBytes(StandardCharsets.UTF_8);
        byte[] ivBytes = AES_FIXED_IV.getBytes(StandardCharsets.UTF_8);
        Cipher cipher = Cipher.getInstance("AES/CBC/PKCS5Padding");
        cipher.init(
            Cipher.ENCRYPT_MODE,
            new SecretKeySpec(keyBytes, "AES"),
            new IvParameterSpec(ivBytes)
        );
        byte[] encrypted = cipher.doFinal(plainText.getBytes(StandardCharsets.UTF_8));
        return Base64.encodeToString(encrypted, Base64.NO_WRAP);
    }

    public static String aesDecrypt(String cipherText, String key) throws Exception {
        byte[] keyBytes = key.getBytes(StandardCharsets.UTF_8);
        byte[] ivBytes = AES_FIXED_IV.getBytes(StandardCharsets.UTF_8);
        Cipher cipher = Cipher.getInstance("AES/CBC/PKCS5Padding");
        cipher.init(
            Cipher.DECRYPT_MODE,
            new SecretKeySpec(keyBytes, "AES"),
            new IvParameterSpec(ivBytes)
        );
        byte[] decoded = Base64.decode(cipherText, Base64.DEFAULT);
        byte[] decrypted = cipher.doFinal(decoded);
        return new String(decrypted, StandardCharsets.UTF_8);
    }

    public static String pbeWithMd5AndDesEncrypt(String plainPassword, String deviceId) throws Exception {
        PBEKeySpec keySpec = new PBEKeySpec(deviceId.toCharArray(), PBE_SALT, PBE_ITERATIONS);
        SecretKeyFactory keyFactory = SecretKeyFactory.getInstance("PBEWithMD5AndDES");
        SecretKey secretKey = keyFactory.generateSecret(keySpec);
        Cipher cipher = Cipher.getInstance("PBEWithMD5AndDES");
        cipher.init(Cipher.ENCRYPT_MODE, secretKey, new PBEParameterSpec(PBE_SALT, PBE_ITERATIONS));
        byte[] encrypted = cipher.doFinal(plainPassword.getBytes(StandardCharsets.UTF_8));
        // Matches C5163e.java: android.util.Base64.encode(bytes, 0) -> Base64.DEFAULT
        return new String(Base64.encode(encrypted, Base64.DEFAULT), StandardCharsets.UTF_8);
    }
}
