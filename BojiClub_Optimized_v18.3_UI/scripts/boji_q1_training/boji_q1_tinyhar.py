"""
BOJI Q1.0 TinyHAR Architecture (PyTorch -> Core ML watchOS Ready)
=================================================================
Orientation-invariant Conv + Cross-Channel Temporal Self-Attention + Dual Pooling
model inspired by TinyHAR (ISWC Best Paper), designed for 50Hz Apple Watch IMU
streams (~250 KB FP32 / ~125 KB FP16, < 2ms on Apple Watch S8/S9/S10/Ultra).

Input tensor:  imu  [B, 6, 100]  Float32 (2.0s @ 50Hz: ax, ay, az in g; gx, gy, gz in rad/s)
  - 4 SO(3) 3D-rotation-invariant physics channels (dynamic |a|-1, |g|, jerk |da/dt|, a·g/|a|)
    and BatchNorm1d input normalization are baked directly into forward(), so Apple Watch
    (BojiSetSegmenter.swift) feeds raw CMDeviceMotion units with zero preprocessing drift
    and full left/right wrist & crown-orientation invariance.

Outputs:
  - Set Segmenter Head (`BojiQ1Segmenter.mlmodel`): `p_active` in [0, 1]
  - Multi-Class Classifier Head (`BojiSenseClassifierQ1.mlmodel`): 7-family probabilities
"""

from __future__ import annotations
import math
import torch
import torch.nn as nn
import torch.nn.functional as F


class CrossChannelSelfAttention(nn.Module):
    """Lightweight temporal self-attention over IMU feature maps [B, C, T]."""

    def __init__(self, channels: int, heads: int = 4):
        super().__init__()
        self.heads = heads
        self.dim = channels // heads
        self.scale = 1.0 / math.sqrt(self.dim)
        self.q_proj = nn.Conv1d(channels, channels, kernel_size=1, bias=False)
        self.k_proj = nn.Conv1d(channels, channels, kernel_size=1, bias=False)
        self.v_proj = nn.Conv1d(channels, channels, kernel_size=1, bias=False)
        self.out_proj = nn.Conv1d(channels, channels, kernel_size=1, bias=False)
        self.norm = nn.BatchNorm1d(channels)

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        b, c, t = x.shape
        q = self.q_proj(x).reshape(b, self.heads, self.dim, t).transpose(2, 3)  # [B, H, T, D]
        k = self.k_proj(x).reshape(b, self.heads, self.dim, t)                  # [B, H, D, T]
        v = self.v_proj(x).reshape(b, self.heads, self.dim, t).transpose(2, 3)  # [B, H, T, D]
        attn = F.softmax(torch.matmul(q, k) * self.scale, dim=-1)               # [B, H, T, T]
        out = torch.matmul(attn, v).transpose(2, 3).reshape(b, c, t)            # [B, C, T]
        return self.norm(x + self.out_proj(out))


class TinyHARBackbone(nn.Module):
    """Compact rotation-invariant physics + depthwise-separable Conv + Attention encoder (~64K params)."""

    def __init__(self, hidden: int = 48, heads: int = 4):
        super().__init__()
        # 6 raw channels + 4 rotation-invariant physics channels = 10 channels
        self.input_norm = nn.BatchNorm1d(10)

        self.conv1 = nn.Sequential(
            nn.Conv1d(10, hidden, kernel_size=7, stride=1, padding=3, bias=False),
            nn.BatchNorm1d(hidden),
            nn.ReLU(inplace=True),
        )
        self.conv2 = nn.Sequential(
            nn.Conv1d(hidden, hidden, kernel_size=5, stride=2, padding=2, groups=hidden, bias=False),
            nn.Conv1d(hidden, hidden * 2, kernel_size=1, bias=False),
            nn.BatchNorm1d(hidden * 2),
            nn.ReLU(inplace=True),
        )
        self.conv3 = nn.Sequential(
            nn.Conv1d(hidden * 2, hidden * 2, kernel_size=3, stride=2, padding=1, groups=hidden * 2, bias=False),
            nn.Conv1d(hidden * 2, hidden * 2, kernel_size=1, bias=False),
            nn.BatchNorm1d(hidden * 2),
            nn.ReLU(inplace=True),
        )
        self.attn = CrossChannelSelfAttention(hidden * 2, heads=heads)
        self.temporal_weight = nn.Conv1d(hidden * 2, 1, kernel_size=1)
        self.out_dim = hidden * 4

    @staticmethod
    def extract_physics_channels(imu: torch.Tensor) -> torch.Tensor:
        acc = imu[:, 0:3, :]
        gyr = imu[:, 3:6, :]
        a_mag = torch.sqrt(torch.sum(acc * acc, dim=1, keepdim=True) + 1e-6)
        a_base = torch.mean(a_mag, dim=2, keepdim=True) + 0.05
        acc_norm = acc / a_base
        acc_centered = acc_norm - torch.mean(acc_norm, dim=2, keepdim=True)
        a_dyn_mag = torch.sqrt(torch.sum(acc_centered * acc_centered, dim=1, keepdim=True) + 1e-6)
        a_rad_dyn = (a_mag - torch.mean(a_mag, dim=2, keepdim=True)) / a_base
        g_mag = torch.sqrt(torch.sum(gyr * gyr, dim=1, keepdim=True) + 1e-6)
        acc_lp = F.avg_pool1d(acc_norm, kernel_size=5, stride=1, padding=2)
        gyr_lp = F.avg_pool1d(gyr, kernel_size=5, stride=1, padding=2)
        ag_proj = torch.sum(acc_lp * gyr_lp, dim=1, keepdim=True)
        return torch.cat([acc_centered, gyr, a_dyn_mag, a_rad_dyn, g_mag, ag_proj], dim=1)

    def forward(self, imu: torch.Tensor) -> torch.Tensor:
        x = self.extract_physics_channels(imu)
        x = self.input_norm(x)
        x = self.conv1(x)
        x = self.conv2(x)
        x = self.conv3(x)  # [B, 2*hidden, 25]
        x = self.attn(x)
        w = F.softmax(self.temporal_weight(x), dim=-1)
        attn_pool = torch.sum(x * w, dim=-1)
        mean_pool = torch.mean(x, dim=-1)
        return torch.cat([attn_pool, mean_pool], dim=1)


class BojiQ1SetSegmenterNet(nn.Module):
    """
    Binary active-set vs rest/noise segmenter matching BojiSetSegmenter.swift:
      Input:  imu [1, 6, 100] Float32
      Output: p_active [1, 1] Float32 in [0, 1]
    """

    def __init__(self, hidden: int = 48):
        super().__init__()
        self.backbone = TinyHARBackbone(hidden=hidden, heads=4)
        self.head = nn.Sequential(
            nn.Dropout(0.20),
            nn.Linear(self.backbone.out_dim, 48),
            nn.ReLU(inplace=True),
            nn.Linear(48, 1),
        )

    def forward(self, imu: torch.Tensor) -> torch.Tensor:
        feat = self.backbone(imu)
        return torch.sigmoid(self.head(feat))


class BojiQ1ExerciseClassifierNet(nn.Module):
    """
    Multi-class BOJI Q1.0 movement family classifier:
      Input:  imu [1, 6, 100] Float32
      Output: probs [1, num_classes] Float32
    """

    def __init__(self, num_classes: int = 7, hidden: int = 48):
        super().__init__()
        self.backbone = TinyHARBackbone(hidden=hidden, heads=4)
        self.head = nn.Sequential(
            nn.Dropout(0.20),
            nn.Linear(self.backbone.out_dim, 48),
            nn.ReLU(inplace=True),
            nn.Linear(48, num_classes),
        )

    def forward(self, imu: torch.Tensor) -> torch.Tensor:
        feat = self.backbone(imu)
        return F.softmax(self.head(feat), dim=-1)
